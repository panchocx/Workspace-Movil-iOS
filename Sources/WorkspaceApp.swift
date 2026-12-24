import SwiftUI
import UniformTypeIdentifiers
import Network
import SafariServices

struct ChatLine: Codable, Identifiable {
    var id = UUID()
    var role: String
    var text: String
}
struct TextAttachment {
    var name: String
    var text: String
}
final class Connection: ObservableObject {
    @Published var online = false
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.online = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label:"workspace.network"))
    }
    deinit { monitor.cancel() }
}
@MainActor
final class LocalStore: ObservableObject {
    @Published var lines: [ChatLine] = []
    @Published var busy = false
    @Published var ready = false
    @Published var notice = ""
    @Published var attachment: TextAttachment?
    @Published var importing = false
    private let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var model: URL { base.appendingPathComponent("modelo.gguf") }
    var history: URL { base.appendingPathComponent("Chat-local.json") }
    init() {
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        ready = FileManager.default.fileExists(atPath: model.path)
        if let data = try? Data(contentsOf: history), let saved = try? JSONDecoder().decode([ChatLine].self, from: data) { lines = saved }
    }
    func save() {
        do { try JSONEncoder().encode(lines).write(to:history, options:.atomic) }
        catch { notice = "No se pudo guardar el historial." }
    }
    func clear() { guard !busy else { return }; lines = []; save() }
    func removeModel() {
        guard !busy && !importing else { return }
        do { try FileManager.default.removeItem(at:model); ready = false; notice = "Modelo eliminado." }
        catch { notice = error.localizedDescription }
    }
    func importFile(_ url: URL, asModel: Bool) {
        guard !busy, !importing else { return }
        importing = true
        let destination = model
        DispatchQueue.global(qos:.userInitiated).async {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize else { throw UserError("Selecciona un archivo válido.") }
                if asModel {
                    guard url.pathExtension.lowercased() == "gguf", size > 8, size <= 1400000000 else { throw UserError("Usa un GGUF de hasta 1.4 GB. Recomendado Qwen 0.5B.") }
                    let f = try FileHandle(forReadingFrom:url)
                    let header = try f.read(upToCount:4)
                    try f.close()
                    guard header == Data("GGUF".utf8) else { throw UserError("El archivo no es un GGUF válido.") }
                    let tmp = destination.deletingLastPathComponent().appendingPathComponent("modelo-temporal.gguf")
                    try? FileManager.default.removeItem(at:tmp)
                    try FileManager.default.copyItem(at:url,to:tmp)
                    if FileManager.default.fileExists(atPath:destination.path) {
                        _ = try FileManager.default.replaceItemAt(destination, withItemAt:tmp)
                    } else { try FileManager.default.moveItem(at:tmp,to:destination) }
                    var stored = destination
                    var flags = URLResourceValues()
                    flags.isExcludedFromBackup = true
                    try? stored.setResourceValues(flags)
                    DispatchQueue.main.async { self.ready = true; self.importing = false; self.notice = "Modelo guardado. Ya puedes probar el modo avión." }
                } else {
                    guard size <= 65536 else { throw UserError("El archivo de texto debe pesar menos de 64 KB.") }
                    let string = try String(contentsOf:url,encoding:.utf8)
                    DispatchQueue.main.async {
                        self.attachment = TextAttachment(name:url.lastPathComponent,text:string)
                        self.importing = false
                        self.notice = "Se incluirá un fragmento del archivo en la próxima consulta."
                    }
                }
            } catch {
                DispatchQueue.main.async { self.importing = false; self.notice = error.localizedDescription }
            }
        }
    }
    func submit(_ message: String) {
        guard ready, !busy, !importing else { return }
        let trimmed = message.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.count <= 1800 else { notice = "Divide la consulta en mensajes de hasta 1800 caracteres."; return }
        func clean(_ s: String) -> String { s.replacingOccurrences(of:"<|im_start|>",with:"").replacingOccurrences(of:"<|im_end|>",with:"").replacingOccurrences(of:"<|endoftext|>",with:"") }
        var prompt = "<|im_start|>system\nEres un asistente de programación local. Responde en español, con ejemplos breves. No afirmes haber ejecutado pruebas; no tienes terminal.\n<|im_end|>\n"
        for line in lines.suffix(2) {
            prompt += "<|im_start|>\(line.role == "user" ? "user" : "assistant")\n\(clean(String(line.text.prefix(450))))<|im_end|>\n"
        }
        let context = attachment.map { "\nArchivo de referencia \(clean($0.name)) (fragmento):\n\(clean(String($0.text.prefix(1600))))" } ?? ""
        prompt += "<|im_start|>user\n\(clean(trimmed))\(context)<|im_end|>\n<|im_start|>assistant\n"
        lines.append(ChatLine(role:"user",text:trimmed + (attachment.map { "\n[Archivo: \($0.name)]" } ?? "")))
        attachment = nil; save(); busy = true; notice = ""
        cw_reset_cancel()
        let path = model.path
        let input = prompt
        DispatchQueue.global(qos:.userInitiated).async {
            var status: Int32 = 0
            let ptr = cw_generate(path,input,384,&status)
            let answer: String = ptr.map { String(cString:$0) } ?? ""
            if let ptr = ptr { cw_free(ptr) }
            DispatchQueue.main.async {
                self.busy = false
                if status == 0 {
                    self.lines.append(ChatLine(role:"assistant",text:answer.isEmpty ? "El modelo no generó respuesta. Prueba una pregunta más breve." : answer))
                } else if status == 3 {
                    if !answer.isEmpty { self.lines.append(ChatLine(role:"assistant",text:answer + "\n[Detenido]")) }
                    self.notice = "Generación detenida."
                } else {
                    self.notice = status == 2 ? "Contexto demasiado largo. Acorta el archivo o mensaje, o inicia un chat nuevo." : "No se pudo cargar o ejecutar el modelo. Usa el Qwen recomendado y libera memoria."
                }
                self.save()
            }
        }
    }
}
struct UserError: LocalizedError {
    var errorDescription: String? { message }
    let message: String
    init(_ message: String) { self.message = message }
}
struct SafariSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url:url) }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}
struct BrowserLink: Identifiable { var id: String { url.absoluteString }; var url:URL }

@main
@MainActor
struct WorkspaceApp: App {
    @StateObject private var store = LocalStore()
    @StateObject private var connection = Connection()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(store).environmentObject(connection).tint(Color(red:0.10,green:0.58,blue:0.55)) }
    }
}
@MainActor
struct RootView: View {
    @EnvironmentObject var store: LocalStore
    @EnvironmentObject var connection: Connection
    @AppStorage("cloudURL") private var cloudURL = ""
    @State private var selected = 0
    @State private var input = ""
    @State private var picker = false
    @State private var importingModel = false
    @State private var browser: BrowserLink?
    @State private var confirmClear = false
    @State private var confirmRemove = false
    @Environment(\.openURL) var openURL
    let modelURL = URL(string:"https://huggingface.co/Qwen/Qwen2.5-Coder-0.5B-Instruct-GGUF/resolve/main/qwen2.5-coder-0.5b-instruct-q4_k_m.gguf")!
    var validCloud: URL? {
        guard let url = URL(string:cloudURL.trimmingCharacters(in:.whitespacesAndNewlines)), url.scheme == "https",
              let host = url.host, host.hasSuffix("-7680.app.github.dev"), url.user == nil, url.password == nil,
              url.port == nil else { return nil }
        return URL(string:"https://"+host+"/")
    }
    var body: some View {
        TabView(selection:$selected) {
            NavigationStack { localView.navigationTitle("Modo local") }
                .tabItem { Label("Local",systemImage:"cpu") }.tag(0)
            NavigationStack { cloudView.navigationTitle("Modo nube") }
                .tabItem { Label("Nube",systemImage:"cloud") }.tag(1)
            NavigationStack { toolsView.navigationTitle("Herramientas") }
                .tabItem { Label("Herramientas",systemImage:"wrench.and.screwdriver") }.tag(2)
            NavigationStack { settingsView.navigationTitle("Configuración") }
                .tabItem { Label("Ajustes",systemImage:"gearshape") }.tag(3)
        }
        .sheet(item:$browser) { link in SafariSheet(url:link.url).ignoresSafeArea() }
        .fileImporter(isPresented:$picker,allowedContentTypes:importingModel ? [.data] : [.data,.plainText]) { result in
            switch result {
            case .success(let url): store.importFile(url,asModel:importingModel)
            case .failure(let error): store.notice = error.localizedDescription
            }
        }
        .confirmationDialog("¿Eliminar historial local?",isPresented:$confirmClear,titleVisibility:.visible) {
            Button("Eliminar",role:.destructive) { store.clear() }
        }
        .confirmationDialog("¿Eliminar modelo descargado?",isPresented:$confirmRemove,titleVisibility:.visible) {
            Button("Eliminar",role:.destructive) { store.removeModel() }
        }
    }
    var localView: some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:store.ready ? "checkmark.circle.fill" : "arrow.down.circle")
                Text(store.ready ? "Modelo guardado en este iPhone" : "Modelo pendiente")
                Spacer()
                Text("OFFLINE").font(.caption.weight(.bold))
            }.font(.subheadline).padding(12).background(.thinMaterial)
            if !store.ready {
                VStack(alignment:.leading,spacing:16) {
                    Text("IA en tu teléfono").font(.title.bold())
                    Text("Descarga el modelo una vez. Después podrás consultar código sin Wi-Fi ni datos.")
                        .foregroundStyle(.secondary)
                    Button { openURL(modelURL) } label: { Label("Descargar Qwen · 491 MB",systemImage:"arrow.down.circle") }.buttonStyle(.borderedProminent)
                    Button { selectFile(model:true) } label: { Label("Importar archivo GGUF",systemImage:"folder") }.buttonStyle(.bordered)
                    if store.importing { ProgressView("Importando…") }
                    Spacer()
                }.padding(22)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:16) {
                            if store.lines.isEmpty {
                                VStack(alignment:.leading,spacing:10) {
                                    Text("¿Qué vamos a programar?").font(.title2.bold())
                                    Text("Consultas breves, explicación de código y revisión de archivos. El modelo local no ejecuta comandos.").foregroundStyle(.secondary)
                                    Button("Explícame una función de JavaScript") { input = "Explícame cómo crear una función de JavaScript." }.buttonStyle(.bordered)
                                }.padding(.vertical,32)
                            }
                            ForEach(store.lines) { line in
                                VStack(alignment:.leading,spacing:6) {
                                    Text(line.role == "user" ? "Tú" : "IA local").font(.caption.bold()).foregroundStyle(.secondary)
                                    Text(line.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                                }.padding(13).background(line.role == "user" ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:16)).id(line.id)
                            }
                            if store.busy { ProgressView("Generando en el iPhone…").padding() }
                            Color.clear.frame(height:1).id("bottom")
                        }.padding(16)
                    }.onChange(of:store.lines.count) { _ in withAnimation { proxy.scrollTo("bottom",anchor:.bottom) } }
                }
                Divider()
                if let file = store.attachment {
                    HStack {
                        Label(file.name,systemImage:"doc.text").lineLimit(1)
                        Spacer()
                        Button { store.attachment = nil } label: { Image(systemName:"xmark.circle.fill") }
                    }.font(.caption).padding(.horizontal,16).padding(.top,8)
                }
                HStack(alignment:.bottom,spacing:10) {
                    Button { selectFile(model:false) } label: { Image(systemName:"paperclip").font(.title2).frame(width:34,height:44) }.disabled(store.busy || store.importing)
                    TextField("Escribe una consulta",text:$input,axis:.vertical).lineLimit(1...5).padding(10).background(Color.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:16))
                    if store.busy {
                        Button { cw_cancel() } label: { Image(systemName:"stop.circle.fill").font(.largeTitle) }.accessibilityLabel("Detener")
                    } else {
                        Button { let text = input; store.submit(text); if store.busy { input = "" } } label: { Image(systemName:"arrow.up.circle.fill").font(.largeTitle) }.disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || store.importing).accessibilityLabel("Enviar")
                    }
                }.padding(12)
            }
            if !store.notice.isEmpty { Text(store.notice).font(.caption).foregroundStyle(.secondary).padding(10).frame(maxWidth:.infinity,alignment:.leading) }
        }
    }
    var cloudView: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                Label(connection.online ? "Red disponible" : "Sin conexión de red",systemImage:connection.online ? "wifi" : "wifi.slash").font(.subheadline.weight(.semibold))
                Text("Tu Workspace remoto").font(.largeTitle.bold())
                Text("Abre tu aplicación privada de GitHub Codespaces. El historial, archivos y cinco herramientas se conservan allí.").foregroundStyle(.secondary)
                TextField("https://…-7680.app.github.dev",text:$cloudURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).textFieldStyle(.roundedBorder)
                if let url = validCloud {
                    Button { browser = BrowserLink(url:url) } label: { Label("Abrir Workspace",systemImage:"cloud").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent).disabled(!connection.online)
                    Button { openURL(url) } label: { Label("Abrir en Safari",systemImage:"safari") }.buttonStyle(.bordered)
                }
                Link("Reactivar mi Codespace",destination:URL(string:"https://github.com/codespaces")!)
                Text("Si está detenido, reactívalo desde GitHub. La sesión privada se inicia en el navegador, no se guardan claves API en esta app.").font(.footnote).foregroundStyle(.secondary)
                if !connection.online { Button("Ir al modo local") { selected = 0 }.buttonStyle(.bordered) }
            }.padding(20)
        }
    }
    var toolsView: some View {
        List {
            Section("Disponibles en el Workspace remoto") {
                tool("FreeLLMAPI","Enruta modelos disponibles; necesita Internet.","arrow.triangle.branch")
                tool("Ponytail","Simplificación y reducción del trabajo innecesario.","scissors")
                tool("Graphify","Mapa del proyecto y relaciones entre archivos.","point.3.connected.trianglepath.dotted")
                tool("Agent Skills","Habilidades y pruebas de programación.","hammer")
                tool("SkillSpector","Inspección de riesgos de habilidades.","shield.lefthalf.filled")
                Button("Abrir modo nube") { selected = 1 }
            }
            Section("En este iPhone, sin Internet") {
                Label("Modelo Qwen local",systemImage:"cpu")
                Label("Historial local",systemImage:"clock")
                Label("Fragmentos de archivos UTF-8",systemImage:"doc")
                Text("Las cinco herramientas originales no se ejecutan aquí. No hay terminal ni ejecución de pruebas en el motor local.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    var settingsView: some View {
        Form {
            Section("Modelo local") {
                LabeledContent("Estado",value:store.ready ? "Importado" : "No instalado")
                Link("Descargar Qwen 0.5B Q4_K_M",destination:modelURL)
                Button("Importar GGUF") { selectFile(model:true) }.disabled(store.busy || store.importing)
                if store.ready { Button("Eliminar modelo",role:.destructive) { confirmRemove = true }.disabled(store.busy || store.importing) }
            }
            Section("Archivo e historial") {
                if FileManager.default.fileExists(atPath:store.history.path) {
                    ShareLink(item:store.history) { Label("Exportar historial local",systemImage:"square.and.arrow.up") }
                }
                Button("Borrar historial",role:.destructive) { confirmClear = true }.disabled(store.busy)
                Text("Puedes guardar una copia en iCloud Drive desde el menú Compartir. No hay sincronización automática entre el chat local y el remoto.").font(.footnote)
            }
            Section("Conexión") {
                Text(connection.online ? "Red disponible; no garantiza que Codespaces esté activo." : "Sin red detectada.")
                Button("Configurar dirección de Codespaces") { selected = 1 }
            }
        }
    }
    func selectFile(model:Bool) { importingModel = model; picker = true }
    func tool(_ name:String,_ detail:String,_ icon:String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).foregroundStyle(Color.accentColor).frame(width:26)
            VStack(alignment:.leading,spacing:4) { Text(name).font(.headline); Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.vertical,3)
    }
}
