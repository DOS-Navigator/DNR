/* A page as text for the reader in the window of dn, when document.dump.terminal_hyperlinks is on
 *
 * Part of DOS Navigator Revived, under the GPL, version 2, like ELinks.
 *
 * UTF-8 with the escape sequences of terminals:
 *   ESC ] 0 ; title ESC \      once, at the start
 *   ESC ] 7 ; address ESC \    once, where the page was found in the end
 *   ESC ] 1 ; type=... ESC \   once, its MIME type. If it is not text, nothing follows.
 *   ESC ] 1 ; form ESC \       it has something to fill in
 *   ESC ] 1 ; #name=line ESC \ for every anchor, lines counted from 0
 *   ESC ] 8 ; ; address ESC \  start of a link; without address its end. Closed on every line.
 *   ESC [ 1 m, ESC [ 22 m      bold on and off
 * Unlike the usual dump it knows for every character whether it belongs to a link,
 * so links in the columns of tables do not run into each other. */

#ifdef HAVE_CONFIG_H
#include "config.h"
#endif

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "elinks.h"

#include "cache/cache.h"
#include "config/options.h"
#include "document/document.h"
#include "intl/charsets.h"
#include "protocol/uri.h"
#include "terminal/draw.h"
#include "terminal/hardio.h"
#include "util/memory.h"
#include "util/string.h"
#include "viewer/dump/dnr_dump.h"

/* Nothing from a page may end or start a sequence */
static void
add_clean(struct string *out, const char *s)
{
	for (; s && *s; s++)
		if ((unsigned char)*s >= ' ' && *s != 127) add_char_to_string(out, *s);
}

static void
add_osc(struct string *out, const char *code, const char *s)
{
	add_to_string(out, "\033]");
	add_to_string(out, code);
	add_clean(out, s);
	add_to_string(out, "\033\\");
}

static int
is_text(const char *type)
{
	return !type || !strncmp(type, "text/", 5) || strstr(type, "xml") || strstr(type, "json")
	       || strstr(type, "javascript");
}

int
dnr_dump(int fd, struct document *document, struct cache_entry *cached)
{
	struct string out;
	struct tag *tag;
	char *url;
	int *owner = NULL;
	int x, y, i, wide = 0;
	const int cp437 = get_cp_index("cp437");

	if (!get_opt_bool("document.dump.terminal_hyperlinks", NULL)) return 0;
	if (!init_string(&out)) return 1;

	add_osc(&out, "0;", document->title);
	url = get_uri_string(cached->uri, URI_PUBLIC);
	add_osc(&out, "7;", url);
	mem_free_if(url);
	add_osc(&out, "1;type=", cached->content_type);
	if (!is_text(cached->content_type)) goto done;

	for (i = 0; i < document->nlinks; i++)
		if (document->links[i].type != LINK_HYPERTEXT && document->links[i].type != LINK_MAP) {
			add_osc(&out, "1;form", NULL);
			break;
		}
	foreach (tag, document->tags) {
		char line[32];

		add_to_string(&out, "\033]1;#");
		add_clean(&out, tag->name);
		snprintf(line, sizeof(line), "=%d\033\\", tag->y);
		add_to_string(&out, line);
	}

	/* which link, counted from 1, each character belongs to */
	for (y = 0; y < document->height; y++)
		if (document->data[y].length > wide) wide = document->data[y].length;
	if (wide) owner = calloc((size_t)wide * document->height, sizeof(*owner));
	for (i = 0; owner && i < document->nlinks; i++) {
		struct link *link = &document->links[i];

		if (!(link->where ?: link->where_img)) continue;
		for (x = 0; x < link->npoints; x++) {
			struct point *p = &link->points[x];

			if (p->x >= 0 && p->x < wide && p->y >= 0 && p->y < document->height)
				owner[(size_t)p->y * wide + p->x] = i + 1;
		}
	}

	for (y = 0; y < document->height; y++) {
		int bold = 0, open = 0, white = 0;

		for (x = 0; x < document->data[y].length; x++) {
			struct screen_char *ch = &document->data[y].ch.chars[x];
			unicode_val_T c = ch->data;
			int link = owner ? owner[(size_t)y * wide + x] : 0;
			int heavy = !!(ch->attr & SCREEN_ATTR_BOLD);

			if (c == UCS_NO_CHAR) continue;	/* the second half of a wide character */
			if (ch->attr & SCREEN_ATTR_FRAME) c = cp2u(cp437, (unsigned char)c);
			if (c == 0xA0 || !isscreensafe_ucs(c)) c = ' ';
			if (open && link != open) {
				add_to_string(&out, "\033]8;;\033\\");
				open = 0;
			}
			if (c == ' ') {
				/* what comes at the end of a line is left out */
				white++;
				continue;
			}
			/* spaces before a link are not part of it */
			for (; white; white--) add_char_to_string(&out, ' ');
			if (link && !open) {
				struct link *l = &document->links[link - 1];

				add_osc(&out, "8;;", l->where ?: l->where_img);
				open = link;
			}
			if (heavy != bold) {
				add_to_string(&out, heavy ? "\033[1m" : "\033[22m");
				bold = heavy;
			}
			add_to_string(&out, encode_utf8(c));
		}
		if (open) add_to_string(&out, "\033]8;;\033\\");
		if (bold) add_to_string(&out, "\033[22m");
		add_char_to_string(&out, '\n');
	}
	free(owner);
done:
	hard_write(fd, out.source, out.length);
	done_string(&out);
	return 1;
}
