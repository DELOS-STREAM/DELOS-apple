#include "xs_rate.h"

static uint32_t between(uint32_t value, uint32_t least, uint32_t most) { return value > most ? most : value < least ? least : value; }

void xs_rate_init(xs_rate *r, uint32_t ceiling, bool automatic, bool visible_only) {
    *r = (xs_rate){.ceiling = ceiling, .automatic = automatic, .visible_only = visible_only, .current = ceiling};
}

uint32_t xs_rate_second(xs_rate *r, uint32_t received, uint32_t lost, uint32_t repaired) {
    if (!r->automatic) return r->ceiling;
    uint32_t least = r->ceiling < XS_RATE_LEAST ? r->ceiling : XS_RATE_LEAST;
    uint64_t missing = (uint64_t)lost + (r->visible_only ? 0 : repaired);
    if (received == 0 && lost == 0) return r->current; // nothing came: an outage says nothing about the rate
    // Under 1 % is the noise of any Wi-Fi: up by a twentieth; up to 5 %: hold; more: down by a fifth
    uint64_t share = missing * 1000 / (received + missing);
    if (share > 50) r->current = r->current / 5 * 4;
    else if (share < 10) r->current += r->ceiling / 20;
    r->current = between(r->current, least, r->ceiling);
    return r->current;
}
