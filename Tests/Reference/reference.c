/* Reads and writes iPod databases with libgpod.
 *   reference dump <mount>            prints everything it finds, one field per line, texts in hex
 *   reference rewrite <mount>         reads and writes the databases back
 *   reference create <mount> <image>  fills an iPod with three tracks that have something in every field
 * MODEL is the iPod's order number, SIZES the picture sizes that dump looks at. */
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gpod/itdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void text(const char *name, const char *s) {
    printf("%s=", name);
    for (; s && *s; s++) printf("%02x", (unsigned char)*s);
    printf("\n");
}
#define T(f) text(#f, t->f)
#define N(f) printf(#f "=%lld\n", (long long)t->f)
#define STRINGS X(title) X(artist) X(album) X(albumartist) X(genre) X(composer) X(comment) X(grouping) X(sort_title) X(sort_artist) X(sort_album) X(sort_albumartist) X(sort_composer) X(filetype) X(ipod_path)
#define NUMBERS X(id) X(dbid) X(size) X(tracklen) X(bitrate) X(samplerate) X(cd_nr) X(cds) X(track_nr) X(tracks) X(year) X(time_added) X(time_modified) X(time_played) X(last_skipped) \
    X(bookmark_time) X(rating) X(playcount) X(skipcount) X(compilation) X(has_artwork) X(artwork_size) X(artwork_count) X(mhii_link) X(mark_unplayed) X(pregap) X(samplecount) X(postgap) \
    X(gapless_data) X(gapless_track_flag) X(mediatype) X(visible)

static void check(void *ok, GError *e, const char *what) {
    if (!ok) { fprintf(stderr, "%s: %s\n", what, e ? e->message : "?"); exit(1); }
}

int main(int argc, char **argv) {
    GError *e = NULL;
    if (argc < 3) return 64;
    const char *mount = argv[2];
    if (!strcmp(argv[1], "create")) check(GINT_TO_POINTER(itdb_init_ipod(mount, getenv("MODEL"), "Reference", &e)), e, "init");
    Itdb_iTunesDB *db = itdb_parse(mount, &e);
    check(db, e, "parse");
    itdb_device_set_sysinfo(db->device, "FirewireGuid", "0x000A27001A2B3C4D");

    if (!strcmp(argv[1], "dump")) {
        for (GList *l = db->tracks; l; l = l->next) {
            Itdb_Track *t = l->data;
            printf("track\n");
#define X(f) T(f);
            STRINGS
#undef X
#define X(f) N(f);
            NUMBERS
#undef X
            printf("type1=%d\ntype2=%d\n", t->type1, t->type2);
            for (const char *s = getenv("SIZES"); s && *s; s = strchr(s, ',') ? strchr(s, ',') + 1 : NULL) {
                int size = atoi(s);
                GdkPixbuf *p = t->has_artwork == 1 ? itdb_artwork_get_pixbuf(db->device, t->artwork, size, size) : NULL;
                if (!p) continue;
                int w = gdk_pixbuf_get_width(p), h = gdk_pixbuf_get_height(p);
                guchar *c = gdk_pixbuf_get_pixels(p) + h / 2 * gdk_pixbuf_get_rowstride(p) + w / 2 * gdk_pixbuf_get_n_channels(p);
                printf("pixels%d=%dx%d %d,%d,%d\n", size, w, h, c[0] >> 3, c[1] >> 2, c[2] >> 3);
            }
        }
        for (GList *l = db->playlists; l; l = l->next) {
            Itdb_Playlist *t = l->data;
            printf("playlist\n");
            T(name);
            printf("master=%d\nmembers=", itdb_playlist_is_mpl(t));
            for (GList *m = t->members; m; m = m->next) printf("%u ", ((Itdb_Track *)m->data)->id);
            printf("\n");
        }
        return 0;
    }
    if (!strcmp(argv[1], "create")) {
        for (int i = 1; i <= 3; i++) {
            Itdb_Track *t = itdb_track_new();
#define X(f) t->f = g_strdup_printf(#f " %d \xc3\xa4\xf0\x9f\x8e\xb5", i);
            STRINGS
#undef X
            g_free(t->ipod_path); t->ipod_path = NULL;
            g_free(t->filetype); t->filetype = g_strdup(i == 1 ? "Apple Lossless audio file" : i == 2 ? "AAC audio file" : "MPEG audio file");
            t->tracklen = 1000 + i; t->bitrate = 250 + i; t->samplerate = i == 1 ? 48000 : 44100; t->cd_nr = 1; t->cds = 2; t->track_nr = i; t->tracks = 9; t->year = 1990 + i;
            t->rating = 20 * i; t->playcount = 7 + i; t->skipcount = 3 + i; t->compilation = i == 2; t->mediatype = ITDB_MEDIATYPE_AUDIO;
            t->time_played = 1600000000 + i; t->last_skipped = 1600000100 + i; t->bookmark_time = 0;
            t->pregap = 2112; t->postgap = 100 + i; t->samplecount = 44100 + i; t->gapless_data = i == 3 ? 4567 : 0; t->gapless_track_flag = 1;
            itdb_track_add(db, t, -1);
            itdb_playlist_add_track(itdb_playlist_mpl(db), t, -1);
            if (i < 3) check(GINT_TO_POINTER(itdb_track_set_thumbnails(t, argv[3])), NULL, "picture");
            check(GINT_TO_POINTER(itdb_cp_track_to_ipod(t, i == 3 ? "/ipod/source.mp3" : "/ipod/source.m4a", &e)), e, "copy");
        }
        Itdb_Playlist *p = itdb_playlist_new("Favourites", FALSE);
        itdb_playlist_add(db, p, -1);
        itdb_playlist_add_track(p, g_list_last(db->tracks)->data, -1);
        itdb_playlist_add_track(p, db->tracks->data, -1);
    }
    check(GINT_TO_POINTER(itdb_write(db, &e)), e, "write");
    return 0;
}
