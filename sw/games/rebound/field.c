/* field.c - Rebound: the field in sextants, the bricks, the bat and the
 * ball. A cell is drawn from what is in it: the wall, a brick (two cells, a
 * dot's gap at its right and at its foot), or the dots of the ball and the
 * bat; only the cells that change are written.
 */
#include "game.h"

unsigned char bricks[BRICK_ROWS][BRICK_COLS];
int bricks_left;
int bat_x;
int ball_x, ball_y, ball_vx, ball_vy;
int served;

#define SEXTANT 0300
#define FULL 077
#define WALL_INK 8
#define BAT_INK 14
#define BALL_INK 15

static const unsigned char row_ink[BRICK_ROWS] = { 12, 13, 14, 10, 11, 9, 13, 12 };
#define HARD_INK 7              /* a hard brick; hit once, WORN_INK */
#define WORN_INK 8

/* The walls of bricks, a row of 19 a line: '#' a brick, 'S' a hard one (two
   hits), '.' none; they come round again, the ball faster */
static const char *const layouts[][BRICK_ROWS] = {
    { "...................", "...................", "###################",
      "###################", "###################", "###################",
      "###################", "###################" },
    { "SSSSSSSSSSSSSSSSSSS", "#.#.#.#.#.#.#.#.#.#", ".#.#.#.#.#.#.#.#.#.",
      "#.#.#.#.#.#.#.#.#.#", ".#.#.#.#.#.#.#.#.#.", "#.#.#.#.#.#.#.#.#.#",
      "...................", "..................." },
    { ".........#.........", ".......#####.......", ".....####S####.....",
      "...#####SSS#####...", ".....####S####.....", ".......#####.......",
      ".........#.........", "..................." },
    { "##..###..###..###..", "##..###..###..###..", "SS..SSS..SSS..SSS..",
      "##..###..###..###..", "##..###..###..###..", "###################",
      "...................", "..................." },
};
#define LAYOUTS (int)(sizeof layouts / sizeof layouts[0])

static int last_cell = -1;      /* the cell the ball was drawn in */

static uint16_t look(int c, int r)
{
    if (r == 0 || c == 0 || c == COLS - 1)
        return SEXTANT + FULL | TG_COLOUR(WALL_INK, 0) << 8;
    int br = r - BRICK_ROW;
    if (br >= 0 && br < BRICK_ROWS) {
        int k = bricks[br][(c - 1) >> 1];
        if (k) {
            int right = !((c - 1) & 1);
            int ink = k == 3 ? HARD_INK : k == 1 && layouts[level % LAYOUTS][br][(c - 1) >> 1] == 'S'
                      ? WORN_INK : row_ink[br];
            return (SEXTANT + (right ? 017 : 005)) | TG_COLOUR(ink, 0) << 8;
        }
    }
    unsigned bits = 0;
    int ink = BALL_INK;
    if (r == BAT_Y / 3) {
        int b0 = bat_x >> 8;
        for (int x = 2 * c; x < 2 * c + 2; x++)
            if (x >= b0 && x < b0 + BAT_W)
                bits |= 1u << ((BAT_Y % 3) * 2 + (x & 1));
        if (bits)
            ink = BAT_INK;
    }
    int bx = ball_x >> 8, by = ball_y >> 8;
    if (bx >> 1 == c && by / 3 == r && by < H)
        bits |= 1u << ((by % 3) * 2 + (bx & 1));
    return bits ? (uint16_t)((SEXTANT + bits) | TG_COLOUR(ink, 0) << 8) : ' ';
}

static void draw(int c, int r)
{
    TG_CELL(c, FIELD_ROW + r) = look(c, r);
}

void field_make(int lvl)
{
    bricks_left = 0;
    for (int r = 0; r < BRICK_ROWS; r++)
        for (int c = 0; c < BRICK_COLS; c++) {
            char k = layouts[lvl % LAYOUTS][r][c];
            /* (a brick's hits left; 3 for a hard one not yet hit) */
            bricks[r][c] = (unsigned char)(k == '#' ? 1 : k == 'S' ? 3 : 0);
            bricks_left += k != '.';
        }
    bat_x = (W / 2 - BAT_W / 2) << 8;
    last_cell = -1;
}

void field_draw(void)
{
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < COLS; c++)
            draw(c, r);
}

void bat_draw(void)
{
    for (int c = 1; c < COLS - 1; c++)
        draw(c, BAT_Y / 3);
}

void ball_draw(void)
{
    int by = ball_y >> 8;
    int cell = by < H ? by / 3 * COLS + (ball_x >> 9) : -1;
    if (last_cell >= 0 && last_cell != cell)
        draw(last_cell % COLS, last_cell / COLS);
    if (cell >= 0)
        draw(cell % COLS, cell / COLS);
    last_cell = cell;
}

void serve(void)
{
    served = 0;
    ball_x = bat_x + (BAT_W / 2 << 8);
    ball_y = (BAT_Y - 1) << 8;
    ball_vx = ball_vy = 0;
}

void launch(int dir)
{
    ball_vx = (int)((long)dir * 140 * speed >> 8);
    ball_vy = (int)(-321L * speed >> 8);
    served = 1;
}

int brick_at(int x, int y)
{
    int r = y / 3 - BRICK_ROW, c = x >> 1;
    if (r < 0 || r >= BRICK_ROWS || c < 1 || c > COLS - 2)
        return 0;
    return bricks[r][(c - 1) >> 1] != 0;
}

/* the brick at the dot (x, y) hit */
static unsigned hit(int x, int y)
{
    int r = y / 3 - BRICK_ROW, c = ((x >> 1) - 1) >> 1;
    unsigned char *b = &bricks[r][c];
    unsigned ev;
    if (*b == 3)
        *b = 1;                         /* (a hard one: worn, one hit left) */
    else
        *b = 0;
    if (*b == 0) {
        bricks_left--;
        broken++;
        score += (unsigned long)(BRICK_ROWS - r) * 5 + 10;
        ev = EV_BRICK;
    } else {
        score += 5;
        ev = EV_CLINK;
    }
    draw(2 * c + 1, BRICK_ROW + r);
    draw(2 * c + 2, BRICK_ROW + r);
    return ev;
}

/* the ball off the bat, by where it hit it: further out, flatter */
static const short off_vx[BAT_W] = { -230, -190, -140, -90, -35, 35, 90, 140, 190, 230 };
static const short off_vy[BAT_W] = { -168, -257, -321, -360, -380, -380, -360, -321, -257, -168 };

unsigned ball_frame(void)
{
    unsigned ev = 0;
    int ax = ball_vx < 0 ? -ball_vx : ball_vx, ay = ball_vy < 0 ? -ball_vy : ball_vy;
    int n = (ax > ay ? ax : ay) / 256 + 1;      /* steps of a dot at most */
    for (int i = 0; i < n; i++) {
        int sx = ball_vx / n, sy = ball_vy / n;
        int nx = ball_x + sx, dx = nx >> 8, dy = ball_y >> 8;
        if (dx < LEFT || dx > RIGHT) {
            ball_vx = -ball_vx;
            ev |= EV_WALL;
        } else if (brick_at(dx, dy)) {
            ev |= hit(dx, dy);
            ball_vx = -ball_vx;
        } else
            ball_x = nx;
        int ny = ball_y + sy;
        dx = ball_x >> 8;
        dy = ny >> 8;
        int bat = bat_x >> 8;
        if (dy < TOP) {
            ball_vy = -ball_vy;
            ev |= EV_WALL;
        } else if (brick_at(dx, dy)) {
            ev |= hit(dx, dy);
            ball_vy = -ball_vy;
        } else if (sy > 0 && dy == BAT_Y && (ball_y >> 8) < BAT_Y && dx >= bat && dx < bat + BAT_W) {
            ball_vx = (int)((long)off_vx[dx - bat] * speed >> 8);
            ball_vy = (int)((long)off_vy[dx - bat] * speed >> 8);
            ev |= EV_BAT;
            break;
        } else {
            ball_y = ny;
            if (dy >= H) {
                ev |= EV_LOST;
                break;
            }
        }
    }
    return ev;
}
