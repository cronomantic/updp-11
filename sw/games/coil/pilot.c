/* pilot.c - Coil's autopilot: the snake plays by itself.
 *
 * The body moves on as the snake goes: a body cell k moves from the tail is
 * free after k + 1 moves (more while the snake grows). The search knows it:
 * a breadth-first search from the head where a body cell can be entered if
 * it is free by the time the head gets there. Each turn:
 *   - the shortest way to the meal, if the room left after its first move
 *     (the cells the search reaches from there) holds the snake grown, with
 *     some to spare;
 *   - else the move with the most room, the way it goes winning a tie (it
 *     follows its tail round until the meal is safe to take);
 *   - long without a meal, it takes the meal's way whatever the room.
 *
 * Now and then it lapses: for 2 to 5 turns it keeps its way without looking,
 * (level + 2) times in LAPSE turns.
 */
#include "game.h"

#ifndef LAPSE
#define LAPSE 1024
#endif
#define HUNGRY 400              /* turns without a meal: it takes the risk */

static short queue[CELLS];
static unsigned short dist[CELLS], free_at[CELLS];
static unsigned char first[CELLS];
static unsigned seen[CELLS], body[CELLS], stamp, bstamp;
static int lapse;
static unsigned last_meal;

void pilot_reset(void)
{
    lapse = 0;
    last_meal = 0;
}

static void new_stamp(void)
{
    if (++stamp == 0) {
        for (int i = 0; i < CELLS; i++)
            seen[i] = 0;
        stamp = 1;
    }
}

/* the moves until each body cell is free */
static void mark_body(void)
{
    if (++bstamp == 0) {
        for (int i = 0; i < CELLS; i++)
            body[i] = 0;
        bstamp = 1;
    }
    for (unsigned k = 0; k < snake.len; k++) {
        int c = snake.cell[(snake.tail + k) & (RING - 1)];
        body[c] = bstamp;
        free_at[c] = (unsigned short)(k + 1 + snake.grow);
    }
}

/* the head can be in cell c after d moves */
static int open_at(int c, unsigned d)
{
    int k = arena[c];
    if (k == K_WALL)
        return 0;
    if (k == K_BODY)
        return body[c] == bstamp && d >= free_at[c];
    return 1;
}

/* From the head: the way to the meal (its first move), or -1 */
static int way_to_food(void)
{
    int head = HEAD, n = 0, i = 0;
    if (food < 0)
        return -1;
    new_stamp();
    seen[head] = stamp;
    dist[head] = 0;
    queue[n++] = (short)head;
    while (i < n) {
        int c = queue[i++];
        unsigned d = dist[c] + 1u;
        for (int w = 0; w < 4; w++) {
            int t = c + step[w];
            if (seen[t] == stamp || !open_at(t, d))
                continue;
            seen[t] = stamp;
            dist[t] = (unsigned short)d;
            first[t] = (unsigned char)(c == head ? w : first[c]);
            if (t == food)
                return first[t];
            queue[n++] = (short)t;
        }
    }
    return -1;
}

/* The room after the first move w: the cells reachable from there (up to
   cap), 0 if w cannot be made */
static int room(int w, int cap)
{
    int start = HEAD + step[w], n = 0, i = 0;
    if (!open_at(start, 1))
        return 0;
    new_stamp();
    seen[HEAD] = stamp;
    seen[start] = stamp;
    dist[start] = 1;
    queue[n++] = (short)start;
    while (i < n && n < cap) {
        int c = queue[i++];
        unsigned d = dist[c] + 1u;
        for (int v = 0; v < 4; v++) {
            int t = c + step[v];
            if (seen[t] == stamp || !open_at(t, d))
                continue;
            seen[t] = stamp;
            dist[t] = (unsigned short)d;
            queue[n++] = (short)t;
        }
    }
    return n;
}

int pilot(void)
{
    if (lapse > 0) {
        lapse--;
        return snake.dir;
    }
    if ((int)(tg_rnd() % LAPSE) < level + 2) {
        lapse = 1 + (int)(tg_rnd() % 4);
        return snake.dir;
    }
    mark_body();
    int need = (int)(snake.len + snake.grow) + GROW + 4;
    int cap = 3 * need + 16;
    int w = way_to_food();
    if (w >= 0) {
        if (turn - last_meal > HUNGRY || room(w, cap) >= need)
            return w;
    }
    int best = snake.dir, most = room(snake.dir, cap);
    for (int v = 0; v < 4; v++) {
        if (v == snake.dir)
            continue;
        int r = room(v, cap);
        if (r > most) {
            most = r;
            best = v;
        }
    }
    return best;
}

/* a meal eaten: the hunger starts again */
void pilot_fed(void)
{
    last_meal = turn;
}
