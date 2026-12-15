/* text.h - Edit: the text, in the scratch (sw/utils/common/disk.h), with a
 * gap where it is edited: the text before the gap at the start, the rest at
 * the end. A position is the number of characters before it. The lines end
 * with a LF (the last one, maybe not).
 */
#ifndef TEXT_H
#define TEXT_H

#define TEXT_MAX 65024u         /* characters: what a slot holds */

void tx_loaded(unsigned len);           /* the scratch has len characters from its start */
unsigned tx_len(void);
int tx_get(unsigned pos);               /* (then scr_unmap, some time) */
unsigned tx_bol(unsigned pos);          /* the start of pos's line */
unsigned tx_eol(unsigned pos);          /* its LF, or the text's end */

#endif
