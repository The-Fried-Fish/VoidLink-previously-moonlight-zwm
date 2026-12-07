#ifndef VOIDLINK_EASYTIER_H
#define VOIDLINK_EASYTIER_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define VL_ET_ABI_VERSION 1
/* All operations on a handle must be serialized, off the UI thread.
 * Input UTF-8 strings are borrowed for the duration of the call.
 * Output strings (including errors) belong to the caller: vl_et_free_string().
 * Stop consumes the handle; never use it again. No callbacks cross this ABI.
 */
typedef struct VLEasyTierHandle VLEasyTierHandle;
uint32_t vl_et_abi_version(void);
int32_t vl_et_start(const char *configuration_json, VLEasyTierHandle **handle, char **error);
int32_t vl_et_status(VLEasyTierHandle *handle, char **status_json, char **error);
int32_t vl_et_import_config(const char *toml, const char *local_ipv4, char **configuration_json, char **error);
int32_t vl_et_set_forwards(VLEasyTierHandle *handle, const char *forwards_json, char **error);
void vl_et_stop(VLEasyTierHandle *handle);
void vl_et_free_string(char *value);
#ifdef __cplusplus
}
#endif
#endif
