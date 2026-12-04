/* files.c - Files from C (cc11, docs/cc11.md): written, read back and
 * removed on the RAM disk; what errno says when something fails.
 *
 * libsys's files ([SD:|RAM:]NAME) are written anew or read from the start,
 * one open at a time.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void)
{
    FILE *f = fopen("RAM:NOTES", "w");
    if (!f) {
        perror("RAM:NOTES");
        return 1;
    }
    for (int i = 1; i <= 3; i++)
        fprintf(f, "line %d of the notes\n", i);
    fclose(f);

    f = fopen("RAM:NOTES", "r");
    if (!f) {
        perror("RAM:NOTES");
        return 1;
    }
    char line[40];
    while (fgets(line, sizeof(line), f))
        printf("read: %s", line);
    fclose(f);

    if (remove("RAM:NOTES") == 0)
        printf("removed\n");
    if (!fopen("RAM:NOTES", "r"))
        perror("again");

    char *name = malloc(40);
    strcpy(name, "RAM:A LONGER NAME THAN ALLOWED");
    if (!fopen(name, "w"))
        perror("a long name");
    free(name);

    printf("Press Enter\n");
    getchar();
    return 0;
}
