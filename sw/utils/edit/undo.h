/* undo.h - Edit: the changes of the text, kept so as to undo them
 *
 * The text changes only through here. The changes are kept in groups (what
 * is undone at once), as many as fit in 64 KB of the extra memory, its region
 * 1: the oldest groups are forgotten.
 */
#ifndef UNDO_H
#define UNDO_H

void ud_clear(void);                    /* another text: nothing to undo */
void ud_group(void);                    /* the next change begins a group */
int ud_insert(unsigned pos, const char *s, unsigned n);     /* -1: they do not fit */
void ud_delete(unsigned pos, unsigned n, int after);        /* after: the cursor was past them */
/* the last group undone -> 1, and where the cursor was in *cur; or 0, none */
int ud_undo(unsigned *cur);

#endif
