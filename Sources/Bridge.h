#ifndef CW_BRIDGE_H
#define CW_BRIDGE_H
#include <stdint.h>
char *cw_generate(const char *model_path, const char *prompt, int max_tokens, int *status);
void cw_cancel(void);
void cw_reset_cancel(void);
void cw_free(char *p);
#endif
