#ifndef LOCALAGENT_APPROVAL_GATE_H
#define LOCALAGENT_APPROVAL_GATE_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/* The caller provides cryptographically random IDs and SHA256 bindings. */
typedef struct {
    uint8_t request_id[16];
    uint8_t workspace_id[16];
    uint8_t binding[32];
    uint64_t generation;
    uint64_t expires_mono_ms;
    uint32_t state;
} la_approval_gate;
enum { LA_PENDING = 1, LA_APPROVED = 2, LA_DENIED = 3, LA_CONSUMED = 4 };
enum { LA_OK = 0, LA_BAD_STATE = 1, LA_EXPIRED = 2, LA_MISMATCH = 3 };
void la_gate_init(la_approval_gate *gate, const uint8_t request_id[16],
                  const uint8_t workspace_id[16], const uint8_t binding[32],
                  uint64_t generation, uint64_t expires_mono_ms);
int la_gate_decide(la_approval_gate *gate, int explicitly_approved, uint64_t now_ms);
int la_gate_consume(la_approval_gate *gate, const uint8_t request_id[16],
                    const uint8_t workspace_id[16], const uint8_t binding[32],
                    uint64_t generation, uint64_t now_ms);
void la_gate_invalidate(la_approval_gate *gate);
int la_path_valid(const uint8_t *utf8, size_t length);
#ifdef __cplusplus
}
#endif
#endif
