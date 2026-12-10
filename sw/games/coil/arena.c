/* arena.c - Coil: the arena, its walls by level, the snake and its meals.
 * The arena is kept as each cell's kind; the screen is written only where a
 * move changes it: the new head, the old head now body, the tail left.
 */
#include "game.h"

unsigned char arena[CELLS];
struct snake snake;
int food = -1;
const short step[4] = { -AW, 1, AW, -1 };

/* The walls inside, by level (they come round again, faster): rectangles
   x, y, w, h, none touching the edge or the snake's start (row 3, x 3-6) */
static const signed char walls[][9 * 4 + 1] = {
    { -1 },
    { 8, 9, 24, 1,  8, 18, 24, 1,  -1 },
    { 12, 6, 1, 16,  27, 6, 1, 16,  -1 },
    { 6, 13, 12, 2,  22, 13, 12, 2,  19, 5, 2, 6,  19, 17, 2, 6,  -1 },
    { 6, 7, 10, 1,  6, 8, 1, 4,  24, 7, 10, 1,  33, 8, 1, 4,
      6, 20, 10, 1,  6, 16, 1, 4,  24, 20, 10, 1,  33, 16, 1, 4,  -1 },
    { 10, 7, 1, 14,  29, 7, 1, 14,  14, 10, 12, 1,  14, 17, 12, 1,  -1 },
};
#define LAYOUTS (int)(sizeof walls / sizeof walls[0])

/* the walls' colours, ink | paper << 4, by level */
static const unsigned char wall_colour[] = { 0x19, 0x45, 0x23, 0x5D, 0x68, 0x3B };
static uint16_t wall_cell;

static void put(int cell, uint16_t look)
{
    TG_CELL(cell % AW, AROW + cell / AW) = look;
}

/* a body cell's look: stripes two cells wide that move with it */
static uint16_t body_look(unsigned i)
{
    return i & 2 ? CELL_BODY2 : CELL_BODY;
}

static uint16_t head_look(int dir)
{
    static const uint16_t heads[4] = { CELL_HEAD_U, CELL_HEAD_R, CELL_HEAD_D, CELL_HEAD_L };
    return heads[dir];
}

void arena_make(int lvl)
{
    int i;
    const signed char *w = walls[lvl % LAYOUTS];
    wall_cell = CH_WALL | wall_colour[lvl % LAYOUTS] << 8;
    for (i = 0; i < CELLS; i++) {
        int x = i % AW, y = i / AW;
        arena[i] = x == 0 || y == 0 || x == AW - 1 || y == AH - 1 ? K_WALL : K_EMPTY;
    }
    for (; w[0] >= 0; w += 4)
        for (int y = w[1]; y < w[1] + w[3]; y++)
            for (int x = w[0]; x < w[0] + w[2]; x++)
                arena[y * AW + x] = K_WALL;
    snake.tail = 0;
    snake.len = START_LEN;
    snake.grow = 0;
    snake.dir = RIGHT;
    snake.alive = 1;
    for (i = 0; i < START_LEN; i++) {
        snake.cell[i] = (short)(3 * AW + 3 + i);
        arena[3 * AW + 3 + i] = K_BODY;
    }
    tg_seed(0x51C3u + (unsigned)lvl * 0x2E7u + games * 0x1B5u);
    food_place();
}

void arena_draw(void)
{
    for (int i = 0; i < CELLS; i++)
        put(i, arena[i] == K_WALL ? wall_cell : ' ');
    for (unsigned k = 0; k < snake.len; k++) {
        unsigned r = (snake.tail + k) & (RING - 1);
        put(snake.cell[r], k == snake.len - 1 ? head_look(snake.dir) : body_look(r));
    }
    if (food >= 0)
        put(food, CELL_FRUIT);
}

/* The meal on a random empty cell, not next to the head */
void food_place(void)
{
    int head = HEAD;
    for (int tries = 0; tries < 2000; tries++) {
        int c = (int)(tg_rnd() % CELLS);
        int dx = c % AW - head % AW, dy = c / AW - head / AW;
        if (arena[c] != K_EMPTY || (dx * dx + dy * dy < 9 && tries < 1000))
            continue;
        food = c;
        arena[c] = K_FOOD;
        put(c, CELL_FRUIT);
        return;
    }
    food = -1;
}

int snake_move(int dir)
{
    unsigned h = (snake.tail + snake.len - 1) & (RING - 1);
    int at = snake.cell[h] + step[dir];
    int tail = snake.cell[snake.tail];
    int moves = snake.grow == 0;                /* the tail moves on */
    int k = arena[at];

    snake.dir = dir;
    if (k == K_WALL || (k == K_BODY && !(moves && at == tail))) {
        snake.alive = 0;
        put(snake.cell[h], CELL_DEAD);
        return 0;
    }
    if (moves) {
        arena[tail] = K_EMPTY;
        put(tail, ' ');
        snake.tail = (snake.tail + 1) & (RING - 1);
    } else {
        snake.grow--;
        snake.len++;
    }
    put(snake.cell[h], body_look(h));
    h = (h + 1) & (RING - 1);
    snake.cell[h] = (short)at;
    arena[at] = K_BODY;
    put(at, head_look(dir));
    if (k == K_FOOD) {
        snake.grow += GROW;
        food = -1;
        return 2;
    }
    return 1;
}
