#include "ApprovalGate.h"
#include <string.h>
static int equal_bytes(const uint8_t *a, const uint8_t *b, size_t n) {
    unsigned different = 0;
    for (size_t i = 0; i < n; i++) different |= (unsigned)(a[i] ^ b[i]);
    return different == 0;
}
void la_gate_init(la_approval_gate *g, const uint8_t r[16], const uint8_t w[16],
                  const uint8_t b[32], uint64_t generation, uint64_t expires) {
    memset(g, 0, sizeof(*g));
    memcpy(g->request_id, r, 16); memcpy(g->workspace_id, w, 16);
    memcpy(g->binding, b, 32);
    g->generation = generation; g->expires_mono_ms = expires; g->state = LA_PENDING;
}
int la_gate_decide(la_approval_gate *g, int yes, uint64_t now) {
    if (g->state != LA_PENDING) return LA_BAD_STATE;
    if (now >= g->expires_mono_ms) { g->state = LA_DENIED; return LA_EXPIRED; }
    /* Only literal 1 means a human approval; timeout/delegated/unknown are denial. */
    g->state = yes == 1 ? LA_APPROVED : LA_DENIED;
    return LA_OK;
}
int la_gate_consume(la_approval_gate *g, const uint8_t r[16], const uint8_t w[16],
                    const uint8_t b[32], uint64_t generation, uint64_t now) {
    if (g->state != LA_APPROVED) return LA_BAD_STATE;
    /* Burn authorization even if a later check fails. No retry or replay. */
    g->state = LA_CONSUMED;
    if (now >= g->expires_mono_ms) return LA_EXPIRED;
    if (g->generation != generation || !equal_bytes(g->request_id,r,16) ||
        !equal_bytes(g->workspace_id,w,16) || !equal_bytes(g->binding,b,32))
        return LA_MISMATCH;
    return LA_OK;
}
void la_gate_invalidate(la_approval_gate *g) { g->state = LA_DENIED; }
int la_path_valid(const uint8_t *s, size_t n) {
    if (!s || n == 0 || n > 2048 || s[0] == '/' || s[n-1] == '/') return 0;
    size_t start = 0;
    for (size_t i = 0; i <= n; i++) {
        if (i == n || s[i] == '/') {
            size_t len = i - start;
            if (!len || len > 255 || (len == 1 && s[start] == '.') ||
                (len == 2 && s[start] == '.' && s[start+1] == '.') ||
                (len >= 16 && memcmp(s+start, ".la-transaction-", 16) == 0)) return 0;
            start = i + 1;
        }
    }
    for (size_t i = 0; i < n;) {
        uint32_t cp = s[i++]; unsigned tails = 0; uint32_t minimum = 0;
        if (cp < 0x80) {
            if (cp < 0x20 || cp == 0x7f || cp == '\\') return 0;
            continue;
        }
        if (cp >= 0xc2 && cp <= 0xdf) { cp &= 31; tails = 1; minimum = 0x80; }
        else if (cp >= 0xe0 && cp <= 0xef) { cp &= 15; tails = 2; minimum = 0x800; }
        else if (cp >= 0xf0 && cp <= 0xf4) { cp &= 7; tails = 3; minimum = 0x10000; }
        else return 0;
        if (n-i < tails) return 0;
        for (unsigned j = 0; j < tails; j++) {
            uint8_t ch = s[i++]; if ((ch & 0xc0) != 0x80) return 0;
            cp = (cp << 6) | (ch & 63);
        }
        if (cp < minimum || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) ||
            (cp >= 0x80 && cp <= 0x9f) || cp == 0x2028 || cp == 0x2029 ||
            (cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069)) return 0;
    }
    return 1;
}
