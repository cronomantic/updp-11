/* cc_fetch.c - IF stage of the cycle model: a translation of
 * rtl/core/updp11_fetch.v (QDEPTH = 4, MAX_INFLIGHT = 2), register by
 * register. See cc.h for how the cycle model is evaluated. */
#include "cc.h"

/* updp11_ilen.vh: length (1..3) of the instruction that starts with w */
int cc_ilen(uint16_t w)
{
    int b15 = w >> 15, op3 = (w >> 12) & 7, op6 = (w >> 6) & 077;
    int sm = (w >> 9) & 7, sr = (w >> 6) & 7, dm = (w >> 3) & 7, dr = w & 7;
    int g0 = op3 == 0;
    int is_dop = op3 != 0 && op3 != 7;
    int is_mtps = b15 && g0 && op6 == 064;
    int is_mfps = b15 && g0 && op6 == 067;
    int is_xor = !b15 && op3 == 7 && sm == 4;
    int is_eis = !b15 && op3 == 7 && sm < 4;
    int is_swab = (w >> 6) == 00003;
    int is_sgl = (g0 && ((op6 >= 050 && op6 <= 063) || (!b15 && op6 == 067))) || is_swab;
    int is_jmp = (w >> 6) == 00001;
    int is_jsr = !b15 && ((w >> 9) & 077) == 004;
    int a_en = is_dop || is_mtps || is_xor || is_eis;
    int d_en = is_dop || is_sgl || is_xor || is_mfps || is_jmp || is_jsr;
    int am = (is_mtps || is_eis) ? dm : is_xor ? 0 : sm;
    int ar = (is_mtps || is_eis) ? dr : sr;
    int a_x = a_en && (am == 6 || am == 7 || (ar == 7 && (am == 2 || am == 3)));
    int d_x = d_en && (dm == 6 || dm == 7 || (dr == 7 && (dm == 2 || dm == 3)));
    return 1 + a_x + d_x;
}

void cc_fetch_reset(cc_fetch_t *f)
{
    f->running = 0;
    f->req_valid = 0;
    f->req_addr = 0;
    f->req_live = 0;
    f->fetch_pc = 0;
    f->fl_live = 0;
    f->fl_count = 0;
    f->inflight_cur = 0;
    f->q_count = 0;
    f->q_pc = 0;
    f->qe = 0;
}

/* Outputs that come from registers only */
void cc_fetch_out(const cc_fetch_t *f, cc_ibus_m_t *bus)
{
    bus->stb = f->req_valid;
    bus->cyc = f->req_valid || f->fl_count != 0;
    bus->adr = f->req_addr;
}

/* Clock edge, with this cycle's inputs */
void cc_fetch_clock(cc_fetch_t *f, const cc_fetch_in_t *in)
{
    int acc = f->req_valid && !in->stall;
    int resp = (in->ack || in->err) && f->fl_count != 0;
    int resp_cur = resp && (f->fl_live & 1) && !in->redirect;

    int pop_n = in->redirect ? 0 : in->consume;
    int q_count_n = in->redirect ? 0 : f->q_count - pop_n + resp_cur;
    int inflight_cur_n = in->redirect ? 0 : f->inflight_cur + (acc && f->req_live) - resp_cur;
    int fl_count_n = (f->fl_count + acc - resp) & 3;
    int running_n = f->running || in->redirect;
    uint16_t fetch_pc_n = in->redirect ? in->redirect_pc : f->fetch_pc;
    int q_count_c = in->redirect ? 0 : f->q_count + resp_cur;
    int slot_free = !(f->req_valid && in->stall);
    int issue = slot_free && running_n && !in->hold && (q_count_c + inflight_cur_n < 4) &&
                (fl_count_n < 2);

    /* Next queue: shift out what was consumed and append the response */
    int wpos = f->q_count - pop_n;
    uint16_t qd_n[4];
    uint8_t ql_n[4], qe_n = 0;
    int len_in = resp_cur ? cc_ilen(in->dat) : 0;   /* only used with a response */
    for (int j = 0; j < 4; j++) {
        int src = j + pop_n;
        if (resp_cur && wpos == j) {
            qd_n[j] = in->dat;
            ql_n[j] = (uint8_t)len_in;
            qe_n |= (uint8_t)(in->err << j);
        } else if (src < 4) {
            qd_n[j] = f->qd[src];
            ql_n[j] = f->ql[src];
            qe_n |= (uint8_t)(((f->qe >> src) & 1) << j);
        } else {
            qd_n[j] = f->qd[j];
            ql_n[j] = f->ql[j];
            qe_n |= (uint8_t)(((f->qe >> j) & 1) << j);
        }
    }

    /* Registers */
    f->running = running_n;
    f->inflight_cur = inflight_cur_n & 7;
    f->q_count = q_count_n & 7;
    {
        int e = f->fl_live, c = f->fl_count;
        if (resp) {
            e = (e >> 1) & 1;
            c = (c - 1) & 3;
        }
        if (acc) {
            if (c & 1)
                e = (e & 1) | (f->req_live << 1);
            else
                e = (e & 2) | f->req_live;
        }
        if (in->redirect)
            e = 0;
        f->fl_live = e;
    }
    f->fl_count = fl_count_n;
    if (slot_free) {
        if (issue) {
            f->req_valid = 1;
            f->req_addr = fetch_pc_n & 0xFFFE;
            f->req_live = 1;
            f->fetch_pc = (uint16_t)(fetch_pc_n + 2);
        } else {
            f->req_valid = 0;
            f->fetch_pc = fetch_pc_n;
        }
    } else {
        f->fetch_pc = fetch_pc_n;
        if (in->redirect)
            f->req_live = 0;
    }
    for (int k = 0; k < 4; k++) {
        f->qd[k] = qd_n[k];
        f->ql[k] = ql_n[k];
    }
    f->qe = in->redirect ? 0 : qe_n;
    f->q_pc = in->redirect ? in->redirect_pc : (uint16_t)(f->q_pc + 2 * pop_n);
}
