# Workspace Móvil 2.0 — iPhone

Proyecto SwiftUI para iOS 16 o posterior. **No es una IPA todavía**: compílalo
con la tarea manual de GitHub Actions (macOS). Luego firma la IPA en tu propio
teléfono con SideStore, sin entregar contraseñas ni certificados al repositorio.
Este código no contiene tus secretos ni la URL de tu Codespace.

## Qué incluye
- Local: Qwen2.5-Coder 0.5B Instruct GGUF, descargado e importado una vez. CPU,
  contexto 2048, máximo 384 tokens por respuesta, historial en Documentos.
  Puedes importar un fragmento de texto/código; no se ejecuta código ni comandos.
- Nube: abre la aplicación privada que ya instalaste en el puerto 7680 del
  Codespace. Usa su autenticación normal y sus cinco herramientas, cuando estén
  disponibles. Si el navegador integrado no inicia sesión, abre Safari.
- Exportación manual del historial local a Archivos/iCloud Drive.
- Selección manual de modo; no se envían mensajes locales al servidor por sí solos.

No se han compilado ni probado las pantallas en iOS en el entorno Linux donde se
escribió este proyecto. El rendimiento y la firma deben comprobarse en tu iPhone.
Los cinco complementos no son aplicaciones iOS y no se ejecutan en modo local.
No hay sincronización automática de conversaciones entre nube/local.

## Compilación sin Mac propio
1. Sube únicamente este proyecto a un **repositorio nuevo**, separado de Claude-Workspace.
   Un repositorio público de código genérico puede usar runners estándar gratuitos;
   si lo haces privado, comprueba la cuota de Actions. No publiques archivos de tu
   Codespace, configuraciones de Claude, .env, claves API o contraseñas.
2. En la terminal Bash del Codespace existente, después de subir el ZIP al
   explorador del proyecto, ejecuta:
   ```bash
   cd /workspaces/Claude-Workspace
   unzip -n Workspace_Movil_iOS_Fuente.zip -d /workspaces
   cd /workspaces/ios-hybrid
   git init -b main
   git add .github .gitignore Sources scripts project.yml README.md
   git commit -m "Workspace Movil iOS"
   ```
3. En GitHub, crea un repositorio nuevo llamado Workspace-Movil-iOS, sin
   README inicial. Elige público si te parece bien compartir este código sin
   datos privados, o privado con cuota. Para autenticación de push con workflows
   usa tu propia sesión de GitHub (puede requerir scope workflow). En Bash:
   ```bash
   cd /workspaces/ios-hybrid
   env -u GH_TOKEN -u GITHUB_TOKEN gh auth login --hostname github.com --git-protocol https --web --scopes workflow
   env -u GH_TOKEN -u GITHUB_TOKEN gh auth setup-git
   git remote add origin https://github.com/TU_USUARIO/Workspace-Movil-iOS.git
   env -u GH_TOKEN -u GITHUB_TOKEN git push -u origin main
   ```
   Cambia TU_USUARIO. Si ya existe el repo o remote, no sobrescribas nada.
   No compartas códigos de autorización ni tokens. Los comandos env anteriores
   solo retiran los tokens en esos procesos, no borran tus Codespaces Secrets.
4. En el repositorio: Actions > Compilar IPA iPhone > Run workflow.
   Espera al resultado verde y descarga Workspace-Movil-IPA en Artifacts.
   Descomprime el ZIP de Actions para obtener WorkspaceMovil.ipa.
   El workflow utiliza macos-15 y la biblioteca llama.cpp b5046 con verificación
   SHA-256. Si falla, revisa los logs y no instales un artefacto incompleto.

## Instalación y pruebas
- Instala SideStore según https://docs.sidestore.io/docs/installation/install si aún
  no está instalado. Con la cuenta gratuita hay un máximo de tres apps incluyendo
  SideStore, y la firma dura siete días. Refresca antes de que expire.
- Guarda WorkspaceMovil.ipa en Archivos. En SideStore, My Apps > + > selecciona
  la IPA. Sigue las indicaciones de firma y VPN. No necesita JIT.
- En Nube, copia el enlace HTTPS privado del puerto 7680. Abre Workspace, o
  Safari si el flujo de GitHub no funciona en el navegador integrado.
  Los servicios siguen dependiendo de Internet, Codespaces activo y sus cuotas.
- En Local, toca Descargar Qwen (491 MB). Busca el GGUF en Descargas de Archivos.
  Importa con Importar archivo GGUF. La copia usa espacio adicional; conserva
  espacio libre suficiente y evita modelos de origen desconocido.
- Activa modo avión, desactiva Wi-Fi también, y escribe "Explica una función
  JavaScript". Si funciona, habrás comprobado la inferencia local. Si no,
  revisa el modelo, memoria y compatibilidad. No es Claude ni un agente autónomo.
- Exporta tu historial antes de eliminar la app; el modelo no se respalda.

Documentación: https://github.com/ggml-org/llama.cpp/blob/master/docs/xcframework.md
Modelo oficial: https://huggingface.co/Qwen/Qwen2.5-Coder-0.5B-Instruct-GGUF
