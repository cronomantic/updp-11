/* pilot.c - Crosstide: the autopilot. For now a plain one: up when the next
   slot is clear for the hop's frames, at the docks towards an empty bay. */
#include "game.h"

/* Is the slot whole for the hiker at x from frame t to t + n? */
static int clear(int slot, int x, unsigned t, int n)
{
    struct lane *l = slot_lane(slot);
    if (!l)
        return 1;
    for (int k = 0; k <= n; k++) {
        if (slot < SLOT_BANK ? lane_hits(l, t + k, x + 2, x + 6)
                             : !lane_carries(l, t + k, x + 4))
            return 0;
        if (slot > SLOT_BANK)
            x += lane_step(l, t + k + 1);
    }
    return 1;
}

static int bay_near(int x)              /* the dot of the nearest empty bay */
{
    int best = -1, far = 1000;
    for (int i = 0; i < BAYS; i++) {
        int d = 8 * bay_x[i] + 4 - x;
        if (d < 0)
            d = -d;
        if (!bay_full[i] && d < far) {
            far = d;
            best = 8 * bay_x[i] + 4;
        }
    }
    return best;
}

int pilot(unsigned t)
{
    if (hiker.slot == SLOT_DOCKS - 1 || hiker.slot == SLOT_BANK) {
        int b = bay_near(hiker.x);
        if (hiker.slot == SLOT_DOCKS - 1 && b >= 0 && (b - hiker.x > 3 || hiker.x - b > 3)) {
            int m = b > hiker.x ? RIGHT : LEFT;
            if (clear(hiker.slot, hiker.x + (m == RIGHT ? 8 : -8), t + 1, HOP_FRAMES))
                return m;
        }
    }
    if (hiker.slot + 1 == SLOT_DOCKS) {
        int b = bay_near(hiker.x);
        return b >= 0 && hiker.x + 4 >= b - 4 && hiker.x + 4 < b + 12 ? UP : STILL;
    }
    if (clear(hiker.slot + 1, hiker.x, t + 1, HOP_FRAMES))
        return UP;
    if (!clear(hiker.slot, hiker.x, t + 1, HOP_FRAMES) && hiker.slot > 0 &&
        clear(hiker.slot - 1, hiker.x, t + 1, HOP_FRAMES))
        return DOWN;
    return STILL;
}

void pilot_reset(void)
{
}
