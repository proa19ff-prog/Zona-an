#ifndef ZONAN_CORE_H
#define ZONAN_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ZonanCore ZonanCore;

#define ZONAN_CORE_OK 0
#define ZONAN_CORE_ERR_INVALID_ARG 1
#define ZONAN_CORE_ERR_RUNTIME 2

uint32_t zonan_core_abi_version(void);

int32_t zonan_core_create(
    const char *data_dir_utf8,
    uint8_t portable,
    ZonanCore **out_handle,
    char **out_err
);

void zonan_core_destroy(ZonanCore *handle);

int32_t zonan_core_call_json(
    ZonanCore *handle,
    const char *command_json,
    char **out_json,
    char **out_err
);

void zonan_core_string_free(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* ZONAN_CORE_H */
