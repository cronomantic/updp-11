/* cfg_dump.c - Test of config.c: loads a machine file and prints, per item,
 * "type name" and its numbers in decimal (base, vector, priority, irq...) and
 * its attach list, for sim/emu_check.py to compare with tools/socgen.py. */
#include <stdio.h>

#include "config.h"

static const char *const NUMS[] = {
    "clock_hz", "eis", "reset_pc", "sram", "ram_kb", "cache_kb", "sram_top", "sqi_half",
    "mapping", "base", "kb", "par", "sr0", "vector", "priority", "irq", "tx_vector", "tx_irq",
    "baud", "debugger", "hz", "bits", "cs", "screen", NULL
};

int main(int argc, char **argv)
{
    static cfg_t c;
    char err[300];
    if (argc != 2) {
        fprintf(stderr, "usage: cfg_dump file.emu\n");
        return 2;
    }
    if (cfg_load(&c, argv[1], err, sizeof err)) {
        printf("ERROR %s\n", err);
        return 1;
    }
    for (int i = 0; i < c.nitems; i++) {
        const cfg_item_t *it = &c.item[i];
        printf("%s %s", it->type, it->name);
        for (int k = 0; NUMS[k]; k++)
            if (cfg_str(it, NUMS[k]))
                printf(" %s=%ld", NUMS[k], cfg_num(it, NUMS[k], -1));
        char a[32];
        for (int k = 0; !cfg_list(it, "attach", k, a, sizeof a); k++)
            printf("%s%s", k ? "," : " attach=", a);
        printf("\n");
    }
    return 0;
}
