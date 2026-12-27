#ifndef ZETU_CORE_H
#define ZETU_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

// Both strings use NUL-terminated UTF-8 JSON. Input is borrowed for the call.
// Release each returned string exactly once with zetu_free, never free().
char *zetu_call(const char *request);
void zetu_free(char *response);

#ifdef __cplusplus
}
#endif
#endif
