// The bitrate to ask the sender for (REMB): the fixed one, or an automatic one that gives way to loss and comes back. Plain C, no clock.
#ifndef XS_RATE_H
#define XS_RATE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define XS_RATE_LEAST 2000000u

typedef struct {
    uint32_t ceiling;   // the player's bitrate: the most that is ever asked for
    bool automatic;     // false: always the ceiling
    bool visible_only;  // only loss that no retransmission repaired counts
    uint32_t current;
} xs_rate;

void xs_rate_init(xs_rate *rate, uint32_t ceiling, bool automatic, bool visible_only);
// One second passed in which [received] packets came, [lost] never did and [repaired] came only when asked for again. Returns the bitrate to ask for.
uint32_t xs_rate_second(xs_rate *rate, uint32_t received, uint32_t lost, uint32_t repaired);

#ifdef __cplusplus
}
#endif

#endif
