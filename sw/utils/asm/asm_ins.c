/* asm_ins.c - Asm: the instructions (asm.h) */
#include <string.h>
#include "asm.h"

enum { NONE, TWO, ONE, MULS, BRANCH, SOB, REG_DST, RTS, MARK, SPL, TRAPS };

/* (a branch and the opposite one differ in bit 8) */
static const struct op {
    char name[6];
    uint8_t kind;
    uint16_t code;
} ops[] = {
    {"MOV", TWO, 0010000}, {"CMP", TWO, 0020000}, {"BIT", TWO, 0030000}, {"BIC", TWO, 0040000},
    {"BIS", TWO, 0050000}, {"ADD", TWO, 0060000}, {"SUB", TWO, 0160000}, {"MOVB", TWO, 0110000},
    {"CMPB", TWO, 0120000}, {"BITB", TWO, 0130000}, {"BICB", TWO, 0140000}, {"BISB", TWO, 0150000},
    {"CLR", ONE, 0005000}, {"COM", ONE, 0005100}, {"INC", ONE, 0005200}, {"DEC", ONE, 0005300},
    {"NEG", ONE, 0005400}, {"ADC", ONE, 0005500}, {"SBC", ONE, 0005600}, {"TST", ONE, 0005700},
    {"ROR", ONE, 0006000}, {"ROL", ONE, 0006100}, {"ASR", ONE, 0006200}, {"ASL", ONE, 0006300},
    {"CLRB", ONE, 0105000}, {"COMB", ONE, 0105100}, {"INCB", ONE, 0105200}, {"DECB", ONE, 0105300},
    {"NEGB", ONE, 0105400}, {"ADCB", ONE, 0105500}, {"SBCB", ONE, 0105600}, {"TSTB", ONE, 0105700},
    {"RORB", ONE, 0106000}, {"ROLB", ONE, 0106100}, {"ASRB", ONE, 0106200}, {"ASLB", ONE, 0106300},
    {"SWAB", ONE, 0000300}, {"SXT", ONE, 0006700}, {"MTPS", ONE, 0106400}, {"MFPS", ONE, 0106700},
    {"JMP", ONE, 0000100},
    {"MUL", MULS, 0070000}, {"DIV", MULS, 0071000}, {"ASH", MULS, 0072000}, {"ASHC", MULS, 0073000},
    {"BR", BRANCH, 0000400}, {"BNE", BRANCH, 0001000}, {"BEQ", BRANCH, 0001400},
    {"BGE", BRANCH, 0002000}, {"BLT", BRANCH, 0002400}, {"BGT", BRANCH, 0003000},
    {"BLE", BRANCH, 0003400}, {"BPL", BRANCH, 0100000}, {"BMI", BRANCH, 0100400},
    {"BHI", BRANCH, 0101000}, {"BLOS", BRANCH, 0101400}, {"BVC", BRANCH, 0102000},
    {"BVS", BRANCH, 0102400}, {"BCC", BRANCH, 0103000}, {"BHIS", BRANCH, 0103000},
    {"BCS", BRANCH, 0103400}, {"BLO", BRANCH, 0103400},
    {"SOB", SOB, 0077000}, {"JSOB", SOB, 0}, {"JSR", REG_DST, 0004000}, {"XOR", REG_DST, 0074000},
    {"RTS", RTS, 0000200}, {"MARK", MARK, 0006400}, {"SPL", SPL, 0000230},
    {"EMT", TRAPS, 0104000}, {"TRAP", TRAPS, 0104400},
    {"HALT", NONE, 0}, {"WAIT", NONE, 1}, {"RTI", NONE, 2}, {"BPT", NONE, 3}, {"IOT", NONE, 4},
    {"RESET", NONE, 5}, {"RTT", NONE, 6}, {"NOP", NONE, 0240}, {"CLC", NONE, 0241},
    {"CLV", NONE, 0242}, {"CLZ", NONE, 0244}, {"CLN", NONE, 0250}, {"CCC", NONE, 0257},
    {"SEC", NONE, 0261}, {"SEV", NONE, 0262}, {"SEZ", NONE, 0264}, {"SEN", NONE, 0270},
    {"SCC", NONE, 0277},
};
#define OPS (sizeof ops / sizeof ops[0])

/* the jumps of the source (Jxx, JSOB), in order: the long ones */
#define JUMPS 4096
static uint8_t is_long[JUMPS / 8];
static unsigned njump;

void ins_clear(void)
{
    memset(is_long, 0, sizeof is_long);
}

void ins_pass(void)
{
    njump = 0;
}

static const struct op *find(const char *name)
{
    for (unsigned k = 0; k < OPS; k++)
        if (*name == *ops[k].name && !strcmp(name, ops[k].name))
            return &ops[k];
    return 0;
}

/* Jxx: its branch, Bxx */
static const struct op *find_jump(const char *name)
{
    const struct op *o;
    char b[6];
    if (*name != 'J' || !name[1] || strlen(name) >= sizeof b || !strcmp(name, "JR"))
        return 0;
    strcpy(b, strcmp(name, "JBR") ? name : "BR");
    *b = 'B';
    o = find(b);
    return o && o->kind == BRANCH ? o : 0;
}

int ins_known(const char *name)
{
    return find(name) || find_jump(name);
}

/* the next argument, or 0 with the error */
static char *need(char **args)
{
    char *a = next_arg(args);
    if (!a)
        fail("an operand is missing", "");
    return a;
}

static int reg_arg(char *a)
{
    int r = a ? reg_number(a, (int)strlen(a)) : 0;
    if (r < 0)
        fail("not a register", a);
    return r;
}

static void word_of(const struct operand *o)
{
    if (!o->words)
        ;
    else if (o->pcrel)
        emit_rel(o->w, o->seg);
    else
        emit_word(o->w, o->seg);
}

static int out_of_reach(uint16_t target, uint16_t from)
{
    uint16_t off = (uint16_t)(target - (from + 2));
    return (off & 1) || (uint16_t)(off + 256) > 510;
}

/* (the target's segment: last_seg) */
static void branch(uint16_t code, uint16_t target, uint16_t from)
{
    if (final_pass && last_seg != cur_seg) {
        fail("a branch to another section", "");
        return;
    }
    if (final_pass && out_of_reach(target, from)) {
        fail("branch out of range", "");
        return;
    }
    emit(code | ((uint16_t)(target - (from + 2)) >> 1 & 0377));
}

/* the next jump of the source: is it long? far: it cannot be short */
static int next_long(int far)
{
    unsigned k = njump++;
    uint8_t bit = (uint8_t)(1 << (k & 7)), *p = &is_long[k >> 3];
    if (k >= JUMPS) {
        fail("too many jumps", "");
        return 0;
    }
    if (!final_pass && !(*p & bit) && !undef && (far || last_seg != cur_seg)) {
        *p |= bit;
        changed = 1;
    }
    return *p & bit;
}

static void jump(uint16_t code, uint16_t target, uint16_t from)
{
    if (!next_long(out_of_reach(target, from))) {
        if (!as_err)
            branch(code, target, from);
        return;
    }
    if (code != 0000400)                /* (not JBR) */
        emit((code ^ 0000400) | 2);     /* over the JMP */
    emit(0000167);
    emit_rel(target, last_seg);
}

static void sob(int jsob, int r, uint16_t target, uint16_t from)
{
    uint16_t back = (uint16_t)(from + 2 - target);
    int far = (back & 1) || back > 126;
    if (jsob && next_long(far)) {       /* DEC and JNE */
        emit(0005300 | r);
        jump(0001000, target, (uint16_t)(from + 2));
    } else if (final_pass && last_seg != cur_seg)
        fail("SOB to another section", "");
    else if (final_pass && far)
        fail("SOB out of range", "");
    else
        emit(0077000 | r << 6 | (back >> 1 & 077));
}

void instruction(const char *name, char *args)
{
    uint16_t from = pc, v;
    const struct op *o = find(name);
    struct operand a, b;
    char *x, *y;
    int r;
    if (!o) {
        if (!(o = find_jump(name))) {
            if (!mac_call(name, args))
                fail("unknown instruction", name);
        }
        else if ((x = need(&args))) {
            undef = 0;
            v = expr(x);
            if (!as_err)
                jump(o->code, v, from);
        }
        return;
    }
    switch (o->kind) {
    case NONE:
        emit(o->code);
        break;
    case TWO:
    case MULS:
        x = next_arg(&args);
        y = next_arg(&args);
        if (!y || args) {
            fail("needs 2 operands", name);
            return;
        }
        operand(x, &a);
        if (o->kind == MULS) {          /* (the register second) */
            if (as_err || (r = reg_arg(y)) < 0)
                return;
            emit(o->code | r << 6 | a.field);
            word_of(&a);
            return;
        }
        operand(y, &b);
        emit(o->code | a.field << 6 | b.field);
        word_of(&a);
        word_of(&b);
        break;
    case ONE:
        if ((x = need(&args))) {
            operand(x, &a);
            emit(o->code | a.field);
            word_of(&a);
        }
        break;
    case BRANCH:
        if ((x = need(&args))) {
            v = expr(x);
            if (!as_err)
                branch(o->code, v, from);
        }
        break;
    case SOB:
        r = reg_arg(need(&args));
        if (as_err || !(x = need(&args)))
            return;
        undef = 0;
        v = expr(x);
        if (!as_err)
            sob(!o->code, r, v, from);
        break;
    case REG_DST:
        r = reg_arg(need(&args));
        if (as_err || !(x = need(&args)))
            return;
        operand(x, &a);
        emit(o->code | r << 6 | a.field);
        word_of(&a);
        break;
    case RTS:
        r = reg_arg(need(&args));
        emit(o->code | r);
        break;
    case MARK:
    case SPL:
        if ((x = need(&args))) {
            v = number(x);
            emit(o->code | (v & (o->kind == MARK ? 077 : 7)));
        }
        break;
    case TRAPS:
        x = next_arg(&args);
        v = x && *x ? number(x) : 0;
        emit(o->code | (v & 0377));
    }
}
