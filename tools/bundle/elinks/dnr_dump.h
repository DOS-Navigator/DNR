/* See dnr_dump.c */

#ifndef DNR_DUMP_H
#define DNR_DUMP_H

struct cache_entry;
struct document;

/* Returns 0 when the usual dump is wanted, else 1 */
int dnr_dump(int fd, struct document *document, struct cache_entry *cached);

#endif
