//
// The document engine of DOS Navigator Revived: PDFium behind a pipe, and office_oxide,
// which makes PDF pages of Word and PowerPoint files (../office).
//
// It is linked into dn. To show a document dn starts itself with a hidden argument,
// calls dnr_pdf_start and talks to this code over standard input and output. So a
// damaged or hostile file can only end that child process, and nothing has to be
// unpacked to disk. JavaScript is not compiled in. The caller has switched floating
// point traps off, which Free Pascal has on and C code does not expect.
//
// Request:  verb TAB argument TAB argument ... LF
//           TAB, LF, CR and % inside an argument are written %09 %0A %0D %25
// Reply:    "ok N" LF or "err N" LF, then N bytes
//
// Pages count from 1, a list of pages looks like 1,4,7-9, distances are points
// (1/72 inch) from the top left corner of the page as it is seen.
//
//   open PATH                    see state
//   pass TEXT                    see state; an error when it is wrong
//   new                          an empty document; see state
//   office PATH PICTURE NOTES    a Word, Excel or PowerPoint file; see state. The two words
//                                stand for a picture in text, and above the notes of a slide.
//   state                        lines "name value": pass, pages, signed, edit, undo,
//                                redo, dirty, title. "pass 1" stands alone: a password
//                                is needed. "edit 0": the author does not allow it.
//                                "office 1" is there for a file made by office, which cannot
//                                be changed. "sheets N" stands alone: this is a workbook.
//   sizes FROM COUNT             lines "width height"
//   render PAGE ZOOM DARK X Y W H
//                                ZOOM in 1/1000, the rest in pixels, W = 0 is all;
//                                "width height" LF, then 4 bytes B G R A per pixel
//   text PAGE COLUMNS PRINTED    lines for a character cell screen, with bold and
//                                links as escape sequences, the way ELinks writes
//                                them. PRINTED = 1 keeps the places on the page.
//   links PAGE                   lines "x0 y0 x1 y1 target"; target is a URL or
//                                "#page y"
//   outline                      lines "level page title"
//   find FROM STEP COUNT TEXT    looks at up to COUNT pages, for a short time;
//                                "page N" LF and lines "x0 y0 x1 y1", or "none", or
//                                "more N": go on with page N
//   select PAGE X0 Y0 X1 Y1 MODE MODE 0 characters, 1 words, 2 lines;
//                                "count" LF, count lines "x0 y0 x1 y1", the text
//   order LIST                   keeps these pages, in this order
//   rotate LIST DEGREES
//   insert AT PATH PASSWORD      pages of a PDF, or a JPEG or PNG picture, before page AT
//   extract LIST PATH
//   undo, redo                   see state
//   save PATH
//   picture PATH                 from here on until another one is opened, about, view, change,
//                                back, again and write are the requests, see there too
//   music PATH and others        plays songs, see ../office/src/music.rs. "music-cover PATH" is
//                                like picture. One engine does this all the time and others show
//                                documents, so the music goes on.
//   code-open NAME TEXT and others
//                                colours and names in a program, see ../office/src/code.rs. They
//                                have nothing to do with the document either.
//   text-font, text-line         glyphs for lines in every alphabet, see ../office/src/text.rs
//   sheets, widths, cells, cell, look, copy, sum, edge
//                                of a workbook, see ../office/src/lib.rs
//
#include <errno.h>
#include <locale.h>
#include <math.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <algorithm>
#include <memory>
#include <string>
#include <vector>

#ifdef __FreeBSD__
#include <cpuid.h>
#include <elf.h>
#include <pthread.h>
#endif
#ifdef _WIN32
#include <windows.h>

#include <fcntl.h>
#include <io.h>
#else
#include <poll.h>
#include <unistd.h>
#endif
#ifdef __APPLE__
#include <pthread.h>
#endif
#ifdef __linux__
#include <sys/resource.h>
#endif

#include "public/fpdf_annot.h"
#include "public/fpdf_doc.h"
#include "public/fpdf_edit.h"
#include "public/fpdf_formfill.h"
#include "public/fpdf_ppo.h"
#include "public/fpdf_save.h"
#include "public/fpdf_signature.h"
#include "public/fpdf_text.h"
#include "public/fpdfview.h"
#include "third_party/zlib/zlib.h"

// ../office/src/lib.rs
extern "C" int dnr_office_ask(const char* line, size_t size, const uint8_t** out, size_t* out_size);
extern "C" int dnr_office_tick();
extern "C" int dnr_tool_run();

namespace {

using std::string;
using std::vector;
typedef std::shared_ptr<vector<uint8_t>> Bytes;

constexpr int64_t kMaxPixels = 16 << 20;
constexpr int64_t kMaxFile = sizeof(void*) > 4 ? int64_t{2000} << 20 : int64_t{400} << 20;

struct Box {
  float x0, y0, x1, y1;
};

struct Char {
  int c;
  Box box;     // as it is seen
  float base;  // of the line
  bool bold;
  int link;    // 0, or 1 + its place in the list
  float across;  // where it starts on that line
};

struct Line {
  int from, len;
  Box box;
  float size;
  bool joined;  // a word goes on in the next line
};

struct Link {
  Box box;
  string target;
};

// One change, and what it needs to be made again
struct Step {
  char kind;  // 'o'rder, 'r'otate, 'i'nsert
  vector<int> pages;
  int number;
  Bytes file;
  string password;
};

// Nothing here may need code that runs before main: dn does not start like a C++
// program does. The compiler is told to refuse it.
#define PLAIN [[clang::no_destroy]] constinit

PLAIN string out;
PLAIN string error;

PLAIN Bytes base;           // the file as it was opened; empty for a new document
PLAIN string password;
FPDF_DOCUMENT doc;
FPDF_FORMHANDLE form;
FPDF_FORMFILLINFO form_info;
bool locked;
bool office;        // base was made from a Word or PowerPoint file
int sheets;         // of a workbook, which office keeps
bool picture;       // office keeps that too
PLAIN vector<Step> steps;
size_t done, saved;   // so many of the steps are in the document, and in the file

// The page that is used, which is often the one of the request before
int page_number = -1;
FPDF_PAGE page;
FPDF_TEXTPAGE page_text;
bool have_chars;
PLAIN vector<Char> chars;
PLAIN vector<Line> lines;
PLAIN vector<Link> links;

bool fail(const char* why) {
  error = why;
  return false;
}

void add(const char* format, ...) {
  char buf[512];
  va_list a;
  va_start(a, format);
  vsnprintf(buf, sizeof buf, format, a);
  va_end(a);
  out += buf;
}

void put_rune(string* s, int c) {
  if (c < 0x80) {
    *s += static_cast<char>(c);
  } else if (c < 0x800) {
    *s += static_cast<char>(0xC0 | c >> 6);
    *s += static_cast<char>(0x80 | (c & 0x3F));
  } else if (c < 0x10000) {
    *s += static_cast<char>(0xE0 | c >> 12);
    *s += static_cast<char>(0x80 | (c >> 6 & 0x3F));
    *s += static_cast<char>(0x80 | (c & 0x3F));
  } else {
    *s += static_cast<char>(0xF0 | c >> 18);
    *s += static_cast<char>(0x80 | (c >> 12 & 0x3F));
    *s += static_cast<char>(0x80 | (c >> 6 & 0x3F));
    *s += static_cast<char>(0x80 | (c & 0x3F));
  }
}

// Text from a document is untrusted: nothing that a terminal would act on
int clean(int c) {
  if (c < 32 || (c >= 127 && c <= 160) || (c >= 0x2000 && c < 0x200B) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x3000)
    return ' ';
  if ((c >= 0xD800 && c < 0xE000) || c == 0xFFFE || c == 0xFFFF || c > 0x10FFFF) return 0xFFFD;
  return c;
}

// UTF-16 in memory of the document, one line
string plain16(const vector<uint16_t>& w, bool keep_lines = false) {
  string s;
  for (size_t i = 0; i < w.size() && w[i]; i++) {
    int c = w[i];
    if (c >= 0xD800 && c < 0xDC00 && i + 1 < w.size() && w[i + 1] >= 0xDC00 && w[i + 1] < 0xE000)
      c = 0x10000 + ((c - 0xD800) << 10) + (w[++i] - 0xDC00);
    if (keep_lines && c == '\r') continue;
    if (keep_lines && c == '\n') {
      s += '\n';
      continue;
    }
    put_rune(&s, clean(c));
  }
  return s;
}

vector<uint16_t> to16(const string& s) {
  vector<uint16_t> w;
  for (size_t i = 0; i < s.size();) {
    unsigned char b = s[i++];
    int n = b >= 0xF0 ? 3 : b >= 0xE0 ? 2 : b >= 0xC0 ? 1 : 0;
    int c = n == 3 ? b & 7 : n == 2 ? b & 15 : n == 1 ? b & 31 : b;
    while (n-- && i < s.size()) c = c << 6 | (s[i++] & 0x3F);
    if (c >= 0x10000) {
      w.push_back(static_cast<uint16_t>(0xD800 + ((c - 0x10000) >> 10)));
      w.push_back(static_cast<uint16_t>(0xDC00 + ((c - 0x10000) & 0x3FF)));
    } else {
      w.push_back(static_cast<uint16_t>(c));
    }
  }
  w.push_back(0);
  return w;
}

// ---- files

FILE* open_file(const string& path, bool write) {
#ifdef _WIN32
  vector<uint16_t> w = to16(path);
  return _wfopen(reinterpret_cast<const wchar_t*>(w.data()), write ? L"wb" : L"rb");
#else
  return fopen(path.c_str(), write ? "wb" : "rb");
#endif
}

Bytes read_file(const string& path) {
  FILE* f = open_file(path, false);
  if (!f) {
    error = string("the file cannot be opened: ") + strerror(errno);
    return nullptr;
  }
  auto b = std::make_shared<vector<uint8_t>>();
#ifdef _WIN32
  _fseeki64(f, 0, SEEK_END);
  int64_t size = _ftelli64(f);
#else
  fseeko(f, 0, SEEK_END);
  int64_t size = ftello(f);
#endif
  rewind(f);
  if (size <= 0 || size > kMaxFile) {
    fclose(f);
    error = size == 0 ? "the file is empty" : size < 0 ? "this is not a file" : "the file is too big";
    return nullptr;
  }
  b->resize(static_cast<size_t>(size));
  size_t n = fread(b->data(), 1, b->size(), f);
  bool bad = n != b->size();
  fclose(f);
  if (bad) {
    error = "the file cannot be read";
    return nullptr;
  }
  return b;
}

struct Writer : FPDF_FILEWRITE {
  FILE* f;
  static int Put(FPDF_FILEWRITE* self, const void* data, unsigned long size) {
    return fwrite(data, 1, size, static_cast<Writer*>(self)->f) == size;
  }
};

bool write_pdf(FPDF_DOCUMENT d, const string& path) {
  Writer w;
  w.version = 1;
  w.WriteBlock = Writer::Put;
  w.f = open_file(path, true);
  if (!w.f) {
    error = string("the file cannot be written: ") + strerror(errno);
    return false;
  }
  bool ok = FPDF_SaveAsCopy(d, &w, FPDF_NO_INCREMENTAL);
  ok = !ferror(w.f) && ok;
  ok = !fclose(w.f) && ok;
  return ok || fail("the file could not be written completely");
}

// ---- documents

FPDF_DOCUMENT load(const Bytes& b, const string& pass) {
  FPDF_DOCUMENT d = FPDF_LoadMemDocument64(b->data(), b->size(), pass.empty() ? nullptr : pass.c_str());
  if (!d) {
    switch (FPDF_GetLastError()) {
      case FPDF_ERR_PASSWORD: error = pass.empty() ? "the document needs its password" : "wrong password"; break;
      case FPDF_ERR_SECURITY: error = "the document is protected in a way that is not known here"; break;
      default: error = "this is not a PDF document, or it is damaged";
    }
  }
  return d;
}

void forget_page() {
  if (page_text) FPDFText_ClosePage(page_text);
  if (page) {
    if (form) FORM_OnBeforeClosePage(page, form);
    FPDF_ClosePage(page);
  }
  page_text = nullptr;
  page = nullptr;
  page_number = -1;
  have_chars = false;
}

void close_doc() {
  forget_page();
  if (form) FPDFDOC_ExitFormFillEnvironment(form);
  if (doc) FPDF_CloseDocument(doc);
  form = nullptr;
  doc = nullptr;
}

void use(FPDF_DOCUMENT d) {
  close_doc();
  doc = d;
  // for the contents of form fields, which are drawn but cannot be changed here
  memset(&form_info, 0, sizeof form_info);
  form_info.version = 1;
  form = FPDFDOC_InitFormFillEnvironment(doc, &form_info);
  if (form) FPDF_SetFormFieldHighlightAlpha(form, 0);
}

bool need_doc() {
  if (locked) return fail("the document needs its password");
  if (sheets) return fail("this is a workbook");
  return doc || fail("no document is open");
}

bool may_edit() {
  if (office) return false;
  if (!base) return true;  // a new document
  // one that was opened with the owner's password allows everything
  unsigned long p = FPDF_GetDocPermissions(doc);
  return p & (1 << 3) || p & (1 << 10);
}

bool need_edit() {
  if (!need_doc()) return false;
  if (office) return fail("Office files can be read here, but not changed");
  return may_edit() || fail("the author of this document does not allow changes");
}

bool use_page(const string& number) {
  if (!need_doc()) return false;
  int n = atoi(number.c_str()) - 1;
  if (n < 0 || n >= FPDF_GetPageCount(doc)) return fail("there is no such page");
  if (n == page_number) return true;
  forget_page();
  page = FPDF_LoadPage(doc, n);
  if (!page) return fail("the page is damaged");
  page_number = n;
  if (form) FORM_OnAfterLoadPage(page, form);
  return true;
}

// "1,4,7-9" as numbers from 0
bool page_list(const string& text, int count, vector<int>* pages) {
  vector<bool> seen(count);
  for (const char* s = text.c_str(); *s;) {
    char* e;
    long a = strtol(s, &e, 10), b = a;
    if (e == s) return fail("this is not a list of pages");
    if (*e == '-') {
      s = e + 1;
      b = strtol(s, &e, 10);
      if (e == s) return fail("this is not a list of pages");
    }
    if (a < 1 || a > count || b < 1 || b > count) return fail("there is no such page");
    for (;; a += a < b ? 1 : -1) {
      if (seen[a - 1]) return fail("a page is in the list twice");
      seen[a - 1] = true;
      pages->push_back(static_cast<int>(a) - 1);
      if (a == b) break;
    }
    if (*e && *e != ',') return fail("this is not a list of pages");
    s = *e ? e + 1 : e;
  }
  return !pages->empty() || fail("no pages are given");
}

string meta(const char* name) {
  unsigned long n = FPDF_GetMetaText(doc, name, nullptr, 0);
  vector<uint16_t> w(n / 2 + 1);
  if (n) FPDF_GetMetaText(doc, name, w.data(), n);
  return plain16(w);
}

bool ask_office(const string& line, string* to);

bool do_state() {
  if (sheets) {
    add("pass 0\nsheets %d\n", sheets);
    return true;
  }
  if (picture) return ask_office("about", &out);
  if (!doc && !locked) return fail("no document is open");
  add("pass %d\n", locked);
  if (locked) return true;
  if (office) out += "office 1\n";
  add("pages %d\nsigned %d\nedit %d\nundo %d\nredo %d\ndirty %d\ntitle ", FPDF_GetPageCount(doc),
      std::max(0, FPDF_GetSignatureCount(doc)), may_edit(), static_cast<int>(done), static_cast<int>(steps.size() - done), done != saved);
  out += meta("Title") + "\n";
  return true;
}

void start_steps() {
  steps.clear();
  done = saved = 0;
}

// Asks office; the answer is added to what goes back
bool ask_office(const string& line, string* to) {
  const uint8_t* p = nullptr;
  size_t n = 0;
  bool ok = dnr_office_ask(line.data(), line.size(), &p, &n);
  (ok ? *to : error).assign(reinterpret_cast<const char*>(p), n);
  return ok;
}

void start_open() {
  close_doc();
  start_steps();
  locked = office = picture = false;
  sheets = 0;
  password.clear();
  base = nullptr;
}

bool do_office(const string& line) {
  start_open();
  string kind;
  if (!ask_office(line, &kind)) return false;
  if (kind.starts_with("sheets ")) {
    sheets = atoi(kind.c_str() + 7);
    return do_state();
  }
  const uint8_t* p = nullptr;
  size_t n = 0;
  if (!dnr_office_ask("pdf", 3, &p, &n)) return fail("the pages could not be made");
  base = std::make_shared<vector<uint8_t>>(p, p + n);
  office = true;
  FPDF_DOCUMENT d = load(base, "");
  if (!d) return fail("the pages could not be made");
  use(d);
  return do_state();
}

bool do_picture(const string& line) {
  start_open();
  return picture = ask_office(line, &out);
}

bool do_open(const vector<string>& a) {
  start_open();
  base = read_file(a[0]);
  if (!base) return false;
  FPDF_DOCUMENT d = load(base, "");
  if (d) use(d);
  else if (FPDF_GetLastError() == FPDF_ERR_PASSWORD) locked = true;
  else return false;
  return do_state();
}

bool do_pass(const vector<string>& a) {
  if (locked) {
    FPDF_DOCUMENT d = load(base, a[0]);
    if (!d) return fail("wrong password");
    password = a[0];
    locked = false;
    use(d);
  }
  return do_state();
}

bool do_new() {
  start_open();
  use(FPDF_CreateNewDocument());
  return do_state();
}

// ---- places on the page

constexpr double kFine = 64;  // PDFium answers in whole numbers

void page_size(float* w, float* h) {
  *w = FPDF_GetPageWidthF(page);
  *h = FPDF_GetPageHeightF(page);
}

void to_view(double x, double y, float* vx, float* vy) {
  float w, h;
  int dx = 0, dy = 0;
  page_size(&w, &h);
  FPDF_PageToDevice(page, 0, 0, static_cast<int>(w * kFine), static_cast<int>(h * kFine), 0, x, y, &dx, &dy);
  *vx = static_cast<float>(dx / kFine);
  *vy = static_cast<float>(dy / kFine);
}

Box view_box(double left, double top, double right, double bottom) {
  float x0, y0, x1, y1;
  to_view(left, top, &x0, &y0);
  to_view(right, bottom, &x1, &y1);
  return {std::min(x0, x1), std::min(y0, y1), std::max(x0, x1), std::max(y0, y1)};
}

void put_box(const Box& b) {
  add("%g %g %g %g", b.x0, b.y0, b.x1, b.y1);
}

bool do_sizes(const vector<string>& a) {
  if (!need_doc()) return false;
  int i = atoi(a[0].c_str()) - 1, n = i + atoi(a[1].c_str()), all = FPDF_GetPageCount(doc);
  if (i < 0) return fail("there is no such page");
  for (; i < n && i < all; i++) {
    FS_SIZEF s = {595, 842};  // for a page that is damaged
    if (!FPDF_GetPageSizeByIndexF(doc, i, &s) || !(s.width >= 1) || !(s.height >= 1)) s = {595, 842};
    add("%g %g\n", s.width, s.height);
  }
  return true;
}

bool do_render(const vector<string>& a) {
  if (!use_page(a[0])) return false;
  double zoom = atoi(a[1].c_str()) / 1000.0;
  int dark = atoi(a[2].c_str()), x = atoi(a[3].c_str()), y = atoi(a[4].c_str()), w = atoi(a[5].c_str()), h = atoi(a[6].c_str());
  float pw, ph;
  page_size(&pw, &ph);
  double fw = round(pw * zoom), fh = round(ph * zoom);
  if (!(fw >= 1 && fh >= 1)) return fail("nothing to draw there");
  if (fw > 200000 || fh > 200000) return fail("the picture would be too big");
  int all_w = static_cast<int>(fw), all_h = static_cast<int>(fh);
  if (w <= 0 || h <= 0) x = y = 0, w = all_w, h = all_h;
  if (x < 0 || y < 0 || x >= all_w || y >= all_h) return fail("nothing to draw there");
  w = std::min(w, all_w - x);
  h = std::min(h, all_h - y);
  if (int64_t{w} * h > kMaxPixels) return fail("the picture would be too big");
  add("%d %d\n", w, h);
  size_t at = out.size(), stride = size_t{4} * w;
  out.resize(at + stride * h, '\xFF');
  uint8_t* p = reinterpret_cast<uint8_t*>(&out[at]);
  FPDF_BITMAP bitmap = FPDFBitmap_CreateEx(w, h, FPDFBitmap_BGRx, p, static_cast<int>(stride));
  if (!bitmap) return fail("not enough memory for the picture");
  FPDF_RenderPageBitmap(bitmap, page, -x, -y, all_w, all_h, 0, FPDF_ANNOT);
  if (form) FPDF_FFLDraw(form, bitmap, page, -x, -y, all_w, all_h, 0, FPDF_ANNOT);
  FPDFBitmap_Destroy(bitmap);
  for (size_t i = 0, n = size_t{static_cast<unsigned>(w)} * h; i < n; i++, p += 4) {
    if (dark) {  // light becomes dark, colours stay what they are
      int add_ = 255 - std::max({p[0], p[1], p[2]}) - std::min({p[0], p[1], p[2]});
      p[0] = static_cast<uint8_t>(p[0] + add_);
      p[1] = static_cast<uint8_t>(p[1] + add_);
      p[2] = static_cast<uint8_t>(p[2] + add_);
    }
    p[3] = 255;
  }
  return true;
}

// ---- links and contents

string target_of(FPDF_DEST dest) {
  int n = dest ? FPDFDest_GetDestPageIndex(doc, dest) : -1;
  if (n < 0 || n >= FPDF_GetPageCount(doc)) return "";
  FPDF_BOOL has_x = 0, has_y = 0, has_zoom = 0;
  FS_FLOAT x = 0, y = 0, zoom = 0;
  int top = 0;
  if (FPDFDest_GetLocationInPage(dest, &has_x, &has_y, &has_zoom, &x, &y, &zoom) && has_y) {
    FS_SIZEF s;
    // good enough for a jump: pages that are turned have it at another edge
    if (FPDF_GetPageSizeByIndexF(doc, n, &s) && y > 0 && y < s.height) top = static_cast<int>(s.height - y);
  }
  char b[32];
  snprintf(b, sizeof b, "#%d %d", n + 1, top);
  return b;
}

string plain8(const string& s) {
  string r;
  for (unsigned char c : s) r += c < 33 || c == 127 ? string() : string(1, static_cast<char>(c));
  return r;
}

string target_of(FPDF_ACTION action) {
  if (!action) return "";
  switch (FPDFAction_GetType(action)) {
    case PDFACTION_GOTO:
      return target_of(FPDFAction_GetDest(doc, action));
    case PDFACTION_URI: {
      unsigned long n = FPDFAction_GetURIPath(doc, action, nullptr, 0);
      string s(n, 0);
      if (n) FPDFAction_GetURIPath(doc, action, &s[0], n);
      return plain8(s.c_str());
    }
    default:
      return "";  // starting programs and opening files is not for a reader
  }
}

void read_links() {
  links.clear();
  int at = 0;
  FPDF_LINK l;
  while (FPDFLink_Enumerate(page, &at, &l)) {
    FS_RECTF r;
    if (!FPDFLink_GetAnnotRect(l, &r)) continue;
    string t = target_of(FPDFLink_GetDest(doc, l));
    if (t.empty()) t = target_of(FPDFLink_GetAction(l));
    if (!t.empty()) links.push_back({view_box(r.left, r.top, r.right, r.bottom), t});
  }
  // addresses that are only text
  FPDF_PAGELINK web = page_text ? FPDFLink_LoadWebLinks(page_text) : nullptr;
  if (!web) return;
  size_t real = links.size();
  for (int i = 0, n = FPDFLink_CountWebLinks(web); i < n; i++) {
    int len = FPDFLink_GetURL(web, i, nullptr, 0);
    vector<uint16_t> w(std::max(len, 1));
    FPDFLink_GetURL(web, i, w.data(), len);
    string t = plain8(plain16(w));
    for (int k = 0, m = FPDFLink_CountRects(web, i); k < m && !t.empty(); k++) {
      double left, top, right, bottom;
      if (!FPDFLink_GetRect(web, i, k, &left, &top, &right, &bottom)) continue;
      Box b = view_box(left, top, right, bottom);
      float x = (b.x0 + b.x1) / 2, y = (b.y0 + b.y1) / 2;
      bool there = false;
      for (size_t j = 0; j < real; j++)
        there |= x >= links[j].box.x0 && x <= links[j].box.x1 && y >= links[j].box.y0 && y <= links[j].box.y1;
      if (!there) links.push_back({b, t});
    }
  }
  FPDFLink_CloseWebLinks(web);
}

void put_outline(FPDF_BOOKMARK parent, int level, int* left) {
  for (FPDF_BOOKMARK b = FPDFBookmark_GetFirstChild(doc, parent); b && *left > 0; b = FPDFBookmark_GetNextSibling(doc, b)) {
    --*left;
    FPDF_DEST dest = FPDFBookmark_GetDest(doc, b);
    if (!dest) {
      FPDF_ACTION action = FPDFBookmark_GetAction(b);
      if (action && FPDFAction_GetType(action) == PDFACTION_GOTO) dest = FPDFAction_GetDest(doc, action);
    }
    int n = dest ? FPDFDest_GetDestPageIndex(doc, dest) : -1;
    unsigned long size = FPDFBookmark_GetTitle(b, nullptr, 0);
    vector<uint16_t> w(size / 2 + 1);
    if (size) FPDFBookmark_GetTitle(b, w.data(), size);
    add("%d %d ", level, n < 0 ? 0 : n + 1);
    out += plain16(w) + "\n";
    if (level < 32) put_outline(b, level + 1, left);
  }
}

// ---- text

void grow(Line* line, const Char& ch) {
  if (ch.box.x1 <= ch.box.x0 || ch.c == 0x200B) return;
  Box& b = line->box;
  if (!line->size) b = ch.box;
  b = {std::min(b.x0, ch.box.x0), std::min(b.y0, ch.box.y0), std::max(b.x1, ch.box.x1), std::max(b.y1, ch.box.y1)};
  line->size = std::max(line->size, ch.box.y1 - ch.box.y0);
}

bool use_chars() {
  if (have_chars) return true;
  if (!page_text) page_text = FPDFText_LoadPage(page);
  chars.clear();
  lines.clear();
  read_links();
  int n = page_text ? FPDFText_CountChars(page_text) : 0;
  FPDF_PAGEOBJECT last = nullptr;
  bool bold = false;
  Line line = {0, 0, {}, 0, false};
  for (int i = 0; i < n; i++) {
    Char ch = {static_cast<int>(FPDFText_GetUnicode(page_text, i)), {0, 0, 0, 0}, 0, false, 0};
#if __SIZEOF_WCHAR_T__ == 2
    if (ch.c >= 0xDC00 && ch.c < 0xE000 && !chars.empty() && chars.back().c >= 0xD800 && chars.back().c < 0xDC00) {
      chars.back().c = 0x10000 + ((chars.back().c - 0xD800) << 10) + (ch.c - 0xDC00);
      ch.c = 0x200B;  // the numbers of the characters must stay those of PDFium
    }
#endif
    FS_RECTF r;
    double x, y;
    if (FPDFText_GetLooseCharBox(page_text, i, &r)) ch.box = view_box(r.left, r.top, r.right, r.bottom);
    if (FPDFText_GetCharOrigin(page_text, i, &x, &y)) to_view(x, y, &ch.across, &ch.base);
    FPDF_PAGEOBJECT o = FPDFText_GetTextObject(page_text, i);
    if (o && o != last) {
      char name[200] = "";
      int flags = 0;
      FPDFText_GetFontInfo(page_text, i, name, sizeof name, &flags);
      bold = FPDFText_GetFontWeight(page_text, i) >= 600 || flags & 0x40000 || strstr(name, "Bold") || strstr(name, "Black");
      last = o;
    }
    ch.bold = bold;
    float cx = (ch.box.x0 + ch.box.x1) / 2, cy = (ch.box.y0 + ch.box.y1) / 2;
    for (size_t k = 0; k < links.size() && !ch.link; k++)
      if (cx >= links[k].box.x0 && cx <= links[k].box.x1 && cy >= links[k].box.y0 && cy <= links[k].box.y1) ch.link = static_cast<int>(k) + 1;
    bool end = ch.c == '\r' || ch.c == '\n';
    // a hyphen that only divides a word at the end of a line
    if (FPDFText_IsHyphen(page_text, i) == 1) {
      line.joined = true;
      ch.c = 0x200B;
    }
    chars.push_back(ch);
    if (!end) {
      grow(&line, ch);
      line.len++;
    }
    if (end || i == n - 1) {
      if (line.len && line.size) lines.push_back(line);
      line = {i + 1, 0, {}, 0, false};
    }
  }
  have_chars = true;
  return true;
}

struct Cell {
  int c, link;
  bool bold;
};

// Columns that a character takes on a terminal
int columns(int c) {
  if ((c >= 0x300 && c < 0x370) || (c >= 0x483 && c < 0x48A) || (c >= 0x591 && c < 0x5BE) || (c >= 0x610 && c < 0x61B) ||
      (c >= 0x64B && c < 0x660) || (c >= 0x200B && c < 0x2010) || (c >= 0x202A && c < 0x202F) || (c >= 0x2060 && c < 0x2070) ||
      (c >= 0x20D0 && c < 0x2100) || (c >= 0xFE00 && c < 0xFE10) || (c >= 0xFE20 && c < 0xFE30) || c == 0xFEFF || c == 0xAD)
    return 0;
  if ((c >= 0x1100 && c < 0x1160) || (c >= 0x2E80 && c < 0xA4D0 && c != 0x303F) || (c >= 0xAC00 && c < 0xD7A4) ||
      (c >= 0xF900 && c < 0xFB00) || (c >= 0xFE30 && c < 0xFE70) || (c >= 0xFF00 && c < 0xFF61) || (c >= 0xFFE0 && c < 0xFFE7) ||
      (c >= 0x1F300 && c < 0x1F650) || (c >= 0x1F900 && c < 0x1FA00) || (c >= 0x20000 && c < 0x40000))
    return 2;
  return 1;
}

// One line of cells, without the spaces at its end
void put_line(const Cell* p, int n) {
  int link = 0;
  bool bold = false;
  while (n > 0 && p[n - 1].c == ' ') n--;
  for (int i = 0; i <= n; i++) {
    int l = i < n ? p[i].link : 0;
    bool b = i < n && p[i].bold;
    if (l != link) {
      if (link) out += "\033]8;;\033\\";
      if (l) out += "\033]8;;" + links[l - 1].target + "\033\\";
      link = l;
    }
    if (b != bold) {
      out += b ? "\033[1m" : "\033[22m";
      bold = b;
    }
    if (i < n) put_rune(&out, p[i].c);
  }
  out += '\n';
}

// A paragraph, wrapped at spaces; Chinese and Japanese may break anywhere
void put_wrapped(const vector<Cell>& t, int width) {
  const Cell* p = t.data();
  int n = static_cast<int>(t.size()), from = 0;
  while (from < n && p[from].c == ' ') from++;
  while (from < n) {
    int i, w = 0, cut = -1;
    for (i = from; i < n; i++) {
      int c = columns(p[i].c);
      if (w + c > width) break;
      w += c;
      if (p[i].c == ' ') cut = i;
      else if (c == 2 && i > from) cut = i + 1;
    }
    if (i < n && p[i].c == ' ') cut = i;
    if (i == n) cut = n;
    else if (cut <= from) cut = std::max(i, from + 1);
    put_line(p + from, cut - from);
    from = cut;
    while (from < n && p[from].c == ' ') from++;
  }
}

bool side_by_side(const Line& a, const Line& b) {
  return fabsf(chars[a.from].base - chars[b.from].base) < a.size * 0.3f && b.box.x0 > a.box.x1 - a.size * 0.2f;
}

bool starts_item(const Line& l) {
  int c = chars[l.from].c, d = l.len > 1 ? chars[l.from + 1].c : 0;
  if (c == 0x2022 || c == 0x25CF || c == 0x25AA || c == 0x25E6 || c == 0x2043 || c == 0x2219 || c == 0xF0B7) return true;
  if ((c == '-' || c == '*' || c == 0x2013) && d == ' ') return true;
  int i = 0;
  while (i < l.len && i < 3 && chars[l.from + i].c >= '0' && chars[l.from + i].c <= '9') i++;
  return i && i + 1 < l.len && (chars[l.from + i].c == '.' || chars[l.from + i].c == ')') && chars[l.from + i + 1].c == ' ';
}

// The text in reading order: paragraphs are joined and wrapped again
void put_flowing(int width) {
  size_t i = 0;
  bool any = false;
  while (i < lines.size()) {
    // the lines that stand below each other, equally big
    size_t k = i + 1;
    Box b = lines[i].box;
    for (; k < lines.size(); k++) {
      const Line &l = lines[k], &p = lines[k - 1];
      bool beside = side_by_side(p, l);
      float gap = l.box.y0 - p.box.y1, ratio = l.size / p.size;
      if (!beside && (gap > p.size * 0.55f || gap < -p.size * 0.6f || ratio > 1.25f || ratio < 0.8f || l.box.x0 > b.x1 || l.box.x1 < b.x0)) break;
      if (chars[l.from].bold != chars[p.from].bold && !beside && (chars[l.from].bold || k == i + 1)) break;
      // an indent starts a paragraph
      if (!beside && k > i + 1 && l.box.x0 - b.x0 > l.size * 0.7f && p.box.x0 - b.x0 < p.size * 0.3f && b.x1 - l.box.x1 < l.size * 4) break;
      b = {std::min(b.x0, l.box.x0), b.y0, std::max(b.x1, l.box.x1), l.box.y1};
    }
    if (any) out += '\n';
    any = true;
    vector<Cell> t;
    bool row = false;  // of a table: it stays a line of its own
    for (; i < k; i++) {
      const Line& l = lines[i];
      for (int j = 0; j < l.len; j++) {
        const Char& ch = chars[l.from + j];
        if (ch.c == 0x200B) continue;
        t.push_back({clean(ch.c), ch.link, ch.bold});
        // a wide gap in the line, as in tables
        if (t.back().c == ' ' && j && j + 1 < l.len && chars[l.from + j + 1].box.x0 - chars[l.from + j - 1].box.x1 > l.size * 1.5f) {
          t.push_back({' ', 0, false});
          row = true;
        }
      }
      if (i + 1 == k || l.joined) continue;
      if (side_by_side(l, lines[i + 1])) {
        t.push_back({' ', 0, false});
        t.push_back({' ', 0, false});
        row |= lines[i + 1].box.x0 - l.box.x1 > l.size * 1.5f;
      } else if (!row && b.x1 - l.box.x1 < l.size * 4 && !starts_item(lines[i + 1])) {
        // the next line belongs to it when this one is full
        t.push_back({' ', t.empty() ? 0 : t.back().link, false});
      } else {
        put_wrapped(t, width);
        t.clear();
        row = false;
      }
    }
    put_wrapped(t, width);
  }
}

// The text where it stands on the page, for tables and forms
void put_printed(int width) {
  struct Piece {
    float x, y;
    const Line* l;
  };
  vector<Piece> p;
  float left = 1e9f, right = 0, advance = 0;
  int n = 0;
  for (const Line& l : lines) {
    p.push_back({l.box.x0, chars[l.from].base, &l});
    left = std::min(left, l.box.x0);
    right = std::max(right, l.box.x1);
    for (int j = 0; j < l.len; j++) {
      const Char& ch = chars[l.from + j];
      if (ch.c > 32 && ch.box.x1 > ch.box.x0) advance += ch.box.x1 - ch.box.x0, n++;
    }
  }
  if (p.empty()) return;
  // cells as wide as the characters usually are, narrower when the page would not fit otherwise
  float unit = n ? advance / n * 0.95f : 5;
  unit = std::max({unit, (right - left) / width, 1.0f});
  auto by_place = [](const Piece& a, const Piece& b) { return a.y != b.y ? a.y < b.y : a.x < b.x; };
  // what stands about equally high is one line
  std::stable_sort(p.begin(), p.end(), by_place);
  for (size_t i = 1; i < p.size(); i++)
    if (p[i].y - p[i - 1].y < std::min(p[i].l->size, p[i - 1].l->size) * 0.3f) p[i].y = p[i - 1].y;
  std::stable_sort(p.begin(), p.end(), by_place);
  float last = p[0].y;
  for (size_t i = 0, k; i < p.size(); i = k) {
    if (p[i].y - last > p[i].l->size * 1.5f) out += '\n';
    last = p[i].y;
    vector<Cell> row;
    int at = 0;
    for (k = i; k < p.size() && p[k].y == p[i].y; k++) {
      const Char* c = &chars[p[k].l->from];
      for (int j = 0; j < p[k].l->len; j++) {
        if (c[j].c == 0x200B && !(j + 1 == p[k].l->len && p[k].l->joined)) continue;
        int code = c[j].c == 0x200B ? '-' : clean(c[j].c);
        int col = static_cast<int>((c[j].box.x0 - left) / unit + 0.5f);
        // a gap in the page is a gap here; otherwise the words stay whole
        if (code != ' ' && (j == 0 || (clean(c[j - 1].c) == ' ' && col - at >= 2))) {
          if (j == 0 && at && col <= at) col = at + 1;
          for (; at < col; at++) row.push_back({' ', 0, false});
        }
        row.push_back({code, c[j].link, c[j].bold});
        at += columns(code);
      }
    }
    put_line(row.data(), static_cast<int>(row.size()));
  }
}

// How often most of the text is turned right as the page is seen
int text_turns() {
  float right = 0, down = 0;
  for (const Line& l : lines) {
    const Char &a = chars[l.from], &b = chars[l.from + l.len - 1];
    right += b.across - a.across;
    down += b.base - a.base;
  }
  if (fabsf(down) > fabsf(right)) return down > 0 ? 1 : 3;
  return right < 0 ? 2 : 0;
}

void turn_page(int rotation) {
  if (page_text) FPDFText_ClosePage(page_text);
  page_text = nullptr;
  have_chars = false;
  FPDFPage_SetRotation(page, rotation & 3);
}

bool do_text(const vector<string>& a) {
  // the text as it was written is better than what the pages tell about it
  if (office && !atoi(a[2].c_str())) return ask_office("text\t" + a[0] + "\t" + a[1], &out);
  if (!use_page(a[0])) return false;
  use_chars();
  int width = std::min(std::max(atoi(a[1].c_str()), 20), 1000);
  // PDFium puts text into order as the page is seen, which is wrong for one that lies on its side
  int rotation = FPDFPage_GetRotation(page), turns = text_turns();
  if (turns) {
    turn_page(rotation - turns + 4);
    use_chars();
  }
  if (atoi(a[2].c_str())) put_printed(width);
  else put_flowing(width);
  if (turns) turn_page(rotation);
  return true;
}

bool do_links(const vector<string>& a) {
  if (!use_page(a[0])) return false;
  use_chars();
  for (const Link& l : links) {
    put_box(l.box);
    out += " " + l.target + "\n";
  }
  return true;
}

// ---- finding and selecting

void put_range(int from, int count, int* boxes) {
  for (int i = 0, n = FPDFText_CountRects(page_text, from, count); i < n; i++) {
    double left, top, right, bottom;
    if (!FPDFText_GetRect(page_text, i, &left, &top, &right, &bottom)) continue;
    put_box(view_box(left, top, right, bottom));
    out += '\n';
    ++*boxes;
  }
}

bool do_find(const vector<string>& a) {
  if (!need_doc()) return false;
  int all = FPDF_GetPageCount(doc), n = atoi(a[0].c_str()) - 1, step = atoi(a[1].c_str()) < 0 ? -1 : 1, count = atoi(a[2].c_str());
  if (n < 0 || n >= all) return fail("there is no such page");
  if (a[3].empty()) return fail("nothing to look for");
  vector<uint16_t> what = to16(a[3]);
  clock_t end = clock() + CLOCKS_PER_SEC / 5;
  for (;; n = (n + step + all) % all) {
    if (count-- <= 0) {
      out += "none\n";
      return true;
    }
    if (use_page(std::to_string(n + 1)) && (page_text || (page_text = FPDFText_LoadPage(page)))) {
      FPDF_SCHHANDLE h = FPDFText_FindStart(page_text, what.data(), 0, 0);
      int boxes = 0;
      while (h && boxes < 1000 && FPDFText_FindNext(h)) {
        if (!boxes) add("page %d\n", n + 1);
        put_range(FPDFText_GetSchResultIndex(h), FPDFText_GetSchCount(h), &boxes);
      }
      if (h) FPDFText_FindClose(h);
      if (boxes) return true;
    }
    if (count > 0 && clock() > end) {
      add("more %d\n", (n + step + all) % all + 1);
      return true;
    }
  }
}

// The character that is meant by a place: first the line, then the place in it
int char_at(float x, float y) {
  int best = -1;
  float least = 1e18f;
  for (size_t i = 0; i < chars.size(); i++) {
    const Box& b = chars[i].box;
    if (b.x1 <= b.x0 || chars[i].c == '\r' || chars[i].c == '\n') continue;
    float dx = x < b.x0 ? b.x0 - x : x > b.x1 ? x - b.x1 : 0, dy = y < b.y0 ? b.y0 - y : y > b.y1 ? y - b.y1 : 0;
    float d = dx + dy * 6;
    if (d < least) least = d, best = static_cast<int>(i);
  }
  return best;
}

bool do_select(const vector<string>& a) {
  if (!use_page(a[0])) return false;
  use_chars();
  int from = char_at(strtof(a[1].c_str(), nullptr), strtof(a[2].c_str(), nullptr));
  int to = char_at(strtof(a[3].c_str(), nullptr), strtof(a[4].c_str(), nullptr)), mode = atoi(a[5].c_str());
  if (from < 0 || to < 0) {
    out += "0\n";
    return true;
  }
  if (from > to) std::swap(from, to);
  auto stop = [mode](int c) { return c == '\r' || c == '\n' || (mode == 1 && clean(c) == ' '); };
  if (mode) {
    while (from > 0 && !stop(chars[from - 1].c)) from--;
    while (to + 1 < static_cast<int>(chars.size()) && !stop(chars[to + 1].c)) to++;
  }
  size_t at = out.size();
  int boxes = 0;
  put_range(from, to - from + 1, &boxes);
  out.insert(at, std::to_string(boxes) + "\n");
  vector<uint16_t> w(to - from + 2);
  FPDFText_GetText(page_text, from, to - from + 1, w.data());
  out += plain16(w, true);
  return true;
}

// ---- pictures

struct Picture {
  int w, h, xres, yres, turn;
  vector<uint8_t> bgr;  // rows of w * 3 bytes; empty for a JPEG, which PDFs can hold as it is
};

uint32_t big(const uint8_t* p, int n) {
  uint32_t v = 0;
  while (n--) v = v << 8 | *p++;
  return v;
}

bool is_png(const vector<uint8_t>& b) {
  return b.size() > 33 && !memcmp(b.data(), "\x89PNG\r\n\x1a\n", 8);
}

bool is_jpeg(const vector<uint8_t>& b) {
  return b.size() > 4 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
}

bool read_png(const vector<uint8_t>& b, Picture* pic) {
  const char* kBad = "the picture is damaged";
  int w = 0, h = 0, depth = 0, type = 0, lace = 0, xres = 0, yres = 0;
  vector<uint8_t> packed, palette, clear;
  for (size_t at = 8; at + 12 <= b.size();) {
    size_t n = big(&b[at], 4);
    const uint8_t *id = &b[at + 4], *d = id + 4;
    if (n > b.size() - at - 12) return fail(kBad);
    if (!memcmp(id, "IHDR", 4) && n >= 13) {
      w = static_cast<int>(big(d, 4));
      h = static_cast<int>(big(d + 4, 4));
      depth = d[8], type = d[9], lace = d[12];
    } else if (!memcmp(id, "PLTE", 4)) {
      palette.assign(d, d + n);
    } else if (!memcmp(id, "tRNS", 4)) {
      clear.assign(d, d + n);
    } else if (!memcmp(id, "pHYs", 4) && n >= 9 && d[8] == 1) {
      xres = static_cast<int>(big(d, 4) * 0.0254 + 0.5);
      yres = static_cast<int>(big(d + 4, 4) * 0.0254 + 0.5);
    } else if (!memcmp(id, "IDAT", 4)) {
      packed.insert(packed.end(), d, d + n);
    } else if (!memcmp(id, "IEND", 4)) {
      break;
    }
    at += n + 12;
  }
  int parts = type == 2 ? 3 : type == 4 ? 2 : type == 6 ? 4 : 1;
  bool deep = depth == 8 || depth == 16;
  if (w <= 0 || h <= 0 || (type != 0 && type != 2 && type != 3 && type != 4 && type != 6) || lace > 1 || (type == 3 && (palette.empty() || depth == 16)) ||
      !(deep || (parts == 1 && (depth == 1 || depth == 2 || depth == 4))))
    return fail(kBad);
  if (int64_t{w} * h > int64_t{100} << 20) return fail("the picture is too big");
  static const int kPass[8][4] = {{0, 0, 8, 8}, {4, 0, 8, 8}, {0, 4, 4, 8}, {2, 0, 4, 4}, {0, 2, 2, 4}, {1, 0, 2, 2}, {0, 1, 1, 2}, {0, 0, 1, 1}};
  int bits = parts * depth, step = std::max(1, bits / 8);
  uint64_t raw_size = 0;
  for (int k = lace ? 0 : 7; k < (lace ? 7 : 8); k++) {
    int64_t pw = (w - kPass[k][0] + kPass[k][2] - 1) / kPass[k][2], ph = (h - kPass[k][1] + kPass[k][3] - 1) / kPass[k][3];
    if (pw > 0 && ph > 0) raw_size += static_cast<uint64_t>((pw * bits + 7) / 8 + 1) * ph;
  }
  vector<uint8_t> raw(static_cast<size_t>(raw_size));
  uLongf got = static_cast<uLongf>(raw.size());
  int z = uncompress(raw.data(), &got, packed.data(), static_cast<uLong>(packed.size()));
  if ((z != Z_OK && z != Z_BUF_ERROR) || got != raw.size()) return fail(kBad);
  *pic = {w, h, xres, yres, 0, vector<uint8_t>(size_t{3} * w * h)};
  uint8_t* p = raw.data();
  for (int k = lace ? 0 : 7; k < (lace ? 7 : 8); k++) {
    int pw = (w - kPass[k][0] + kPass[k][2] - 1) / kPass[k][2], ph = (h - kPass[k][1] + kPass[k][3] - 1) / kPass[k][3];
    if (pw <= 0 || ph <= 0) continue;
    int row = static_cast<int>((int64_t{pw} * bits + 7) / 8);
    const uint8_t* up = nullptr;
    for (int y = 0; y < ph; y++, p += row) {
      int filter = *p++;
      for (int i = 0; i < row; i++) {
        int l = i >= step ? p[i - step] : 0, u = up ? up[i] : 0, c = up && i >= step ? up[i - step] : 0, v = 0;
        if (filter == 1) v = l;
        else if (filter == 2) v = u;
        else if (filter == 3) v = (l + u) / 2;
        else if (filter == 4) {
          int pl = abs(u - c), pu = abs(l - c), pc = abs(l + u - 2 * c);
          v = pl <= pu && pl <= pc ? l : pu <= pc ? u : c;
        } else if (filter) return fail(kBad);
        p[i] = static_cast<uint8_t>(p[i] + v);
      }
      up = p;
      for (int x = 0; x < pw; x++) {
        int r, g, bl, alpha = 255;
        if (deep) {
          const uint8_t* s = p + int64_t{x} * bits / 8;
          int size = depth / 8;
          r = s[0], g = s[parts > 2 ? size : 0], bl = s[parts > 2 ? 2 * size : 0];
          if (type == 4 || type == 6) alpha = s[(parts - 1) * size];
          else if (type == 0 && clear.size() >= 2 && big(s, size) == big(&clear[2 - size], size)) alpha = 0;
          else if (type == 2 && clear.size() >= 6 && big(s, size) == big(&clear[2 - size], size) && big(s + size, size) == big(&clear[4 - size], size) &&
                   big(s + 2 * size, size) == big(&clear[6 - size], size))
            alpha = 0;
        } else {
          int v = p[x * depth / 8] >> (8 - depth - x * depth % 8) & ((1 << depth) - 1);
          if (type == 0 && clear.size() >= 2 && v == clear[1]) alpha = 0;
          r = g = bl = type == 3 ? v : v * 255 / ((1 << depth) - 1);
        }
        if (type == 3) {
          size_t v = static_cast<size_t>(r);
          if (v * 3 + 2 >= palette.size()) return fail(kBad);
          if (v < clear.size()) alpha = clear[v];
          r = palette[v * 3], g = palette[v * 3 + 1], bl = palette[v * 3 + 2];
        }
        uint8_t* d = &pic->bgr[(size_t(y) * kPass[k][3] + kPass[k][1]) * w * 3 + (size_t(x) * kPass[k][2] + kPass[k][0]) * 3];
        // on white paper
        d[0] = static_cast<uint8_t>((bl * alpha + 255 * (255 - alpha)) / 255);
        d[1] = static_cast<uint8_t>((g * alpha + 255 * (255 - alpha)) / 255);
        d[2] = static_cast<uint8_t>((r * alpha + 255 * (255 - alpha)) / 255);
      }
    }
  }
  return true;
}

// Resolution, and how the camera was held
void read_jpeg_head(const vector<uint8_t>& b, Picture* pic) {
  *pic = {0, 0, 0, 0, 0, {}};
  for (size_t at = 2; at + 4 <= b.size() && b[at] == 0xFF;) {
    int kind = b[at + 1];
    size_t n = big(&b[at + 2], 2);
    if (kind == 0xDA || n < 2 || at + 2 + n > b.size()) break;
    const uint8_t* d = &b[at + 4];
    if (kind == 0xE0 && n >= 14 && !memcmp(d, "JFIF", 5) && d[7]) {
      double k = d[7] == 2 ? 2.54 : 1;
      pic->xres = static_cast<int>(big(d + 8, 2) * k + 0.5);
      pic->yres = static_cast<int>(big(d + 10, 2) * k + 0.5);
    }
    if (kind == 0xE1 && n > 20 && !memcmp(d, "Exif\0", 6)) {
      const uint8_t* t = d + 6;
      size_t size = n - 8;
      bool intel = t[0] == 'I';
      auto num = [&](size_t o, int len) -> uint32_t {
        if (o + len > size) return 0;
        uint32_t v = 0;
        for (int i = 0; i < len; i++) v |= uint32_t{t[o + i]} << 8 * (intel ? i : len - 1 - i);
        return v;
      };
      size_t dir = num(4, 4);
      for (uint32_t i = 0, m = num(dir, 2); i < m && i < 200; i++) {
        size_t e = dir + 2 + 12 * size_t{i};
        if (num(e, 2) == 0x112) {
          uint32_t v = num(e + 8, 2);
          pic->turn = v == 3 ? 2 : v == 6 ? 1 : v == 8 ? 3 : 0;
        }
      }
    }
    at += n + 2;
  }
}

int read_part(void* param, unsigned long at, unsigned char* buf, unsigned long size) {
  auto* b = static_cast<vector<uint8_t>*>(param);
  if (at > b->size() || size > b->size() - at) return 0;
  memcpy(buf, b->data() + at, size);
  return 1;
}

// A page as big as the picture; one that would be bigger than A4 is made to fit
bool insert_picture(int at, const Bytes& file) {
  Picture pic;
  if (is_png(*file)) {
    if (!read_png(*file, &pic)) return false;
  } else {
    read_jpeg_head(*file, &pic);
  }
  FPDF_PAGEOBJECT img = FPDFPageObj_NewImageObj(doc);
  bool ok;
  if (pic.bgr.empty()) {
    FPDF_FILEACCESS access = {static_cast<unsigned long>(file->size()), read_part, file.get()};
    ok = FPDFImageObj_LoadJpegFileInline(nullptr, 0, img, &access);
    unsigned int w = 0, h = 0;
    ok = ok && FPDFImageObj_GetImagePixelSize(img, &w, &h) && w && h;
    pic.w = static_cast<int>(w);
    pic.h = static_cast<int>(h);
  } else {
    FPDF_BITMAP bitmap = FPDFBitmap_CreateEx(pic.w, pic.h, FPDFBitmap_BGR, pic.bgr.data(), pic.w * 3);
    ok = bitmap && FPDFImageObj_SetBitmap(nullptr, 0, img, bitmap);
    if (bitmap) FPDFBitmap_Destroy(bitmap);
  }
  if (!ok) {
    FPDFPageObj_Destroy(img);
    return fail("the picture is damaged");
  }
  float w = pic.w * 72.0f / (pic.xres > 10 ? pic.xres : 96), h = pic.h * 72.0f / (pic.yres > 10 ? pic.yres : 96);
  float k = std::min({1.0f, 842 / std::max(w, h), 595 / std::min(w, h)});
  w = std::max(w * k, 1.0f);
  h = std::max(h * k, 1.0f);
  FPDF_PAGE p = FPDFPage_New(doc, at, w, h);
  FS_MATRIX m = {w, 0, 0, h, 0, 0};
  FPDFPageObj_SetMatrix(img, &m);
  FPDFPage_InsertObject(p, img);
  if (pic.turn) FPDFPage_SetRotation(p, pic.turn);
  ok = FPDFPage_GenerateContent(p);
  FPDF_ClosePage(p);
  return ok || fail("the picture could not be added");
}

// ---- changing pages

bool make(const Step& s) {
  forget_page();
  int count = FPDF_GetPageCount(doc);
  if (s.kind == 'o') {
    vector<int> place(count, -1), order;
    for (int n : s.pages) place[n] = 0;
    for (int n = count - 1; n >= 0; n--)
      if (place[n] < 0) FPDFPage_Delete(doc, n);
    for (int n = 0, k = 0; n < count; n++)
      if (place[n] == 0) place[n] = k++;
    bool same = true;
    for (int n : s.pages) {
      same &= place[n] == static_cast<int>(order.size());
      order.push_back(place[n]);
    }
    return same || FPDF_MovePages(doc, order.data(), static_cast<unsigned long>(order.size()), 0) || fail("the pages could not be moved");
  }
  if (s.kind == 'r') {
    for (int n : s.pages) {
      FPDF_PAGE p = FPDF_LoadPage(doc, n);
      if (!p) return fail("the page is damaged");
      FPDFPage_SetRotation(p, (FPDFPage_GetRotation(p) + s.number) & 3);
      FPDF_ClosePage(p);
    }
    return true;
  }
  int at = std::min(s.number, count);
  if (is_png(*s.file) || is_jpeg(*s.file)) return insert_picture(at, s.file);
  FPDF_DOCUMENT from = load(s.file, s.password);
  if (!from) return false;
  bool ok = FPDF_ImportPagesByIndex(doc, from, nullptr, 0, at);
  FPDF_CloseDocument(from);
  return ok || fail("the pages could not be added");
}

// PDFium cannot take changes back, so they are made again on the document as it was
bool rebuild(size_t count) {
  FPDF_DOCUMENT d = base ? load(base, password) : FPDF_CreateNewDocument();
  if (!d) return false;
  use(d);
  for (done = 0; done < count; done++)
    if (!make(steps[done])) return false;
  return true;
}

bool change(Step s) {
  if (!make(s)) {
    string why = error;
    rebuild(done);  // it may be half done
    return fail(why.c_str());
  }
  steps.resize(done);
  if (saved > done) saved = SIZE_MAX;  // what was saved cannot be reached any more
  steps.push_back(std::move(s));
  done++;
  return do_state();
}

bool do_order(const vector<string>& a) {
  Step s = {'o', {}, 0, nullptr, ""};
  return need_edit() && page_list(a[0], FPDF_GetPageCount(doc), &s.pages) && change(std::move(s));
}

bool do_rotate(const vector<string>& a) {
  int by = atoi(a[1].c_str());
  if (by % 90) return fail("pages turn by 90 degrees");
  Step s = {'r', {}, (by / 90) & 3, nullptr, ""};
  return need_edit() && page_list(a[0], FPDF_GetPageCount(doc), &s.pages) && change(std::move(s));
}

bool do_insert(const vector<string>& a) {
  if (!need_edit()) return false;
  Step s = {'i', {}, std::max(atoi(a[0].c_str()) - 1, 0), read_file(a[1]), a[2]};
  return s.file && change(std::move(s));
}

bool do_undo(bool redo) {
  if (!need_doc()) return false;
  if (redo ? done < steps.size() : done > 0) {
    if (redo ? !make(steps[done]) : !rebuild(done - 1)) return false;
    if (redo) done++;
  }
  return do_state();
}

bool do_extract(const vector<string>& a) {
  vector<int> pages;
  if (!need_doc() || !page_list(a[0], FPDF_GetPageCount(doc), &pages)) return false;
  if (!office && !may_edit()) return fail("the author of this document does not allow taking pages out");
  FPDF_DOCUMENT d = FPDF_CreateNewDocument();
  bool ok = FPDF_ImportPagesByIndex(d, doc, pages.data(), static_cast<unsigned long>(pages.size()), 0) || fail("the pages could not be copied");
  ok = ok && write_pdf(d, a[1]);
  FPDF_CloseDocument(d);
  return ok;
}

bool do_save(const vector<string>& a) {
  if (!need_edit()) return false;
  int n = FPDF_GetPageCount(doc);
  if (!n) return fail("a document needs at least one page");
  forget_page();
  if (!write_pdf(doc, a[0])) return false;
  // never replace a good file with one that cannot be opened
  Bytes b = read_file(a[0]);
  FPDF_DOCUMENT d = b ? load(b, password) : nullptr;
  bool ok = d && FPDF_GetPageCount(d) == n;
  if (d) FPDF_CloseDocument(d);
  if (!ok) return fail("what was written cannot be read again");
  saved = done;
  return do_state();
}

// ---- the conversation

string unescape(const string& s) {
  string r;
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] == '%' && i + 2 < s.size() && isxdigit(static_cast<unsigned char>(s[i + 1])) && isxdigit(static_cast<unsigned char>(s[i + 2]))) {
      r += static_cast<char>(strtol(s.substr(i + 1, 2).c_str(), nullptr, 16));
      i += 2;
    } else {
      r += s[i];
    }
  }
  return r;
}

bool answer(const string& line) {
  static const char* kOffice[] = {"sheets", "widths", "cells", "cell", "look", "copy", "sum", "edge"};
  string first = line.substr(0, line.find('\t'));
  if (first == "office") return do_office(line);
  if (first == "picture" || first == "music-cover") return do_picture(line);
  if (first.compare(0, 5, "music") == 0 || first.compare(0, 5, "code-") == 0 || first.compare(0, 5, "text-") == 0) return ask_office(line, &out);
  if (picture && first != "open" && first != "new") return ask_office(line, &out);
  for (const char* v : kOffice)
    if (first == v) return sheets ? ask_office(line, &out) : fail("this is not a workbook");
  vector<string> a;
  for (size_t at = 0;;) {
    size_t e = line.find('\t', at);
    a.push_back(unescape(line.substr(at, e == string::npos ? e : e - at)));
    if (e == string::npos) break;
    at = e + 1;
  }
  string verb = a[0];
  a.erase(a.begin());
  static const struct {
    const char* name;
    size_t args;
    bool (*run)(const vector<string>&);
  } kVerbs[] = {
      {"open", 1, do_open}, {"pass", 1, do_pass}, {"new", 0, [](const vector<string>&) { return do_new(); }},
      {"state", 0, [](const vector<string>&) { return do_state(); }}, {"sizes", 2, do_sizes}, {"render", 7, do_render},
      {"text", 3, do_text}, {"links", 1, do_links},
      {"outline", 0, [](const vector<string>&) {
         int left = 20000;
         return need_doc() && (put_outline(nullptr, 0, &left), true);
       }},
      {"find", 4, do_find}, {"select", 6, do_select}, {"order", 1, do_order}, {"rotate", 2, do_rotate}, {"insert", 3, do_insert},
      {"extract", 2, do_extract}, {"undo", 0, [](const vector<string>&) { return do_undo(false); }},
      {"redo", 0, [](const vector<string>&) { return do_undo(true); }}, {"save", 1, do_save}};
  for (const auto& v : kVerbs)
    if (verb == v.name) return a.size() >= v.args ? v.run(a) : fail("something is missing in the request");
  return fail("this request is not known");
}

// Waits for the next line, and keeps the music going. False when dn is gone.
bool next_line(string* line) {
  static char buffer[4096];
  static size_t at, size;
  line->clear();
  for (;;) {
    while (at < size) {
      char c = buffer[at++];
      if (c == '\n') return true;
      *line += c;
    }
    for (int wait; (wait = dnr_office_tick()) >= 0;) {
#ifdef _WIN32
      HANDLE in = reinterpret_cast<HANDLE>(_get_osfhandle(0));
      DWORD there = 0;
      bool good = true;
      for (ULONGLONG until = GetTickCount64() + wait;; Sleep(5)) {
        good = PeekNamedPipe(in, nullptr, 0, nullptr, &there, nullptr);
        if (!good || there || GetTickCount64() >= until) break;
      }
      if (!good || there) break;
#else
      pollfd p = {0, POLLIN, 0};
      if (poll(&p, 1, wait) > 0) break;
#endif
    }
    int n;
    do n = static_cast<int>(read(0, buffer, sizeof buffer));
    while (n < 0 && errno == EINTR);
    if (n <= 0) return false;
    at = 0;
    size = n;
  }
}

void start_pdfium() {
#ifdef _WIN32
  // PDFium asks the C library of Windows for small letters, which has only those of ASCII before this
  setlocale(LC_CTYPE, "");
#endif
  FPDF_LIBRARY_CONFIG config;
  memset(&config, 0, sizeof config);
  config.version = 2;
#ifdef __APPLE__
  // for text whose font is not in the document
  static const char* kFonts[] = {"/System/Library/Fonts", "/System/Library/Fonts/Supplemental", "/Library/Fonts", nullptr};
  config.m_pUserFontPaths = kFonts;
#endif
  FPDF_InitLibraryWithConfig(&config);
}

int engine_main() {
  // Free Pascal turns a crash into a message; here it just ends the process
  signal(SIGFPE, SIG_DFL);
  signal(SIGSEGV, SIG_DFL);
  signal(SIGILL, SIG_DFL);
#ifdef SIGBUS
  signal(SIGBUS, SIG_DFL);
#endif
  dnr_tool_run();  // which only comes back when dn did not start itself for a tool
#ifdef _WIN32
  _setmode(0, _O_BINARY);
  _setmode(1, _O_BINARY);
#endif
  start_pdfium();
  string line;
  while (next_line(&line)) {
    if (line.empty()) continue;
    out.clear();
    bool ok = answer(line);
    if (!ok) out = error;
    printf("%s %zu\n", ok ? "ok" : "err", out.size());
    if (fwrite(out.data(), 1, out.size(), stdout) != out.size() || fflush(stdout)) break;  // dn is gone
    if (out.capacity() > 1 << 20) string().swap(out);
  }
  close_doc();
  FPDF_DestroyLibrary();
  return 0;
}

// Files can hold things in things in things, and reading them takes a deep stack
constexpr size_t kStack = size_t{sizeof(void*) > 4 ? 256u : 64u} << 20;

#if defined(_WIN32)
DWORD WINAPI windows_thread(void*) { return static_cast<DWORD>(engine_main()); }

int deep_main() {
  DWORD code = 1;
  HANDLE h = CreateThread(nullptr, kStack, windows_thread, nullptr, STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
  if (!h) return engine_main();
  WaitForSingleObject(h, INFINITE);
  GetExitCodeThread(h, &code);
  return static_cast<int>(code);
}
#elif defined(__APPLE__)
void* mac_thread(void*) {
  engine_main();
  return nullptr;
}

int deep_main() {
  pthread_attr_t a;
  pthread_t t;
  pthread_attr_init(&a);
  if (pthread_attr_setstacksize(&a, kStack) || pthread_create(&t, &a, mac_thread, nullptr)) return engine_main();
  pthread_join(t, nullptr);
  return 0;
}
#else
int deep_main() {
#ifdef __linux__
  // it grows up to this limit, which is asked for only when it is reached
  rlimit r;
  if (!getrlimit(RLIMIT_STACK, &r) && r.rlim_cur < kStack) {
    r.rlim_cur = std::min<rlim_t>(kStack, r.rlim_max);
    setrlimit(RLIMIT_STACK, &r);
  }
#endif
  return engine_main();  // FreeBSD gives 512 MB
}
#endif

}  // namespace

// dn is a Pascal program and brings no C library, so the one linked in here is
// started first. This never returns.
// For the search, see office/src/seek.rs: the text of all pages, one after the other. 0: it cannot be read
extern "C" int dnr_pdf_words(const uint8_t* data, size_t size, void (*give)(void*, const unsigned short*, int), void* to) {
  static bool started = false;
  if (!started) start_pdfium();
  started = true;
  FPDF_DOCUMENT d = FPDF_LoadMemDocument64(data, size, nullptr);
  if (!d) return 0;
  vector<unsigned short> text;
  for (int i = 0, n = FPDF_GetPageCount(d); i < n && i < 5000; i++) {
    FPDF_PAGE p = FPDF_LoadPage(d, i);
    if (!p) continue;
    if (FPDF_TEXTPAGE t = FPDFText_LoadPage(p)) {
      int count = FPDFText_CountChars(t);
      if (count > 0) {
        text.assign(count + 1, 0);
        int got = FPDFText_GetText(t, 0, count, text.data());
        if (got > 1) give(to, text.data(), got - 1);
      }
      FPDFText_ClosePage(t);
    }
    FPDF_ClosePage(p);
  }
  FPDF_CloseDocument(d);
  return 1;
}

extern "C" {
#if defined(_WIN32)
// usually in the start code of programs, which is not used here
int _crt_atexit(void (*f)(void));
int atexit(void (*f)(void)) { return _crt_atexit(f); }

// The C runtime of Windows is a DLL that starts itself. dn must also run where it is
// missing, so coff.py turns the imports into a table, which is filled in here.
struct Import {
  const char *dll, *name;
  void** where;
};
extern Import dnr_imports[];
static void absent() { _exit(3); }

const char* dnr_pdf_start(void*(__stdcall* load_dll)(const char*), void*(__stdcall* find)(void*, const char*)) {
  void* dll = nullptr;
  const char* loaded = nullptr;
  for (Import* i = dnr_imports; i->dll; i++) {
    if (i->dll != loaded) dll = load_dll(i->dll), loaded = i->dll;
    *i->where = dll ? find(dll, i->name) : nullptr;
    // without the C library nothing works, and nothing has been started yet
    if (!*i->where && strstr(i->dll, "crt")) return i->name;
    // something that only a newer Windows has: PDFs can be read without it
    if (!*i->where) *i->where = reinterpret_cast<void*>(absent);
  }
  exit(deep_main());
}
#elif defined(__linux__)
int __libc_start_main(int (*)(int, char**, char**), int, char**, void (*)(void), void (*)(void), void (*)(void));
static int linux_main(int, char**, char**) { return deep_main(); }
void dnr_pdf_start(int argc, char** argv) { __libc_start_main(linux_main, argc, argv, nullptr, nullptr, nullptr); }
#elif defined(__FreeBSD__)
// What the start code of a static program does there (lib/csu), without which not even malloc works
extern char** environ;
extern const char* __progname;
void _init_tls(void);
void _libpthread_init(void*);  // of libthr, which otherwise starts itself
extern const Elf64_Rela __rela_iplt_start[] __attribute__((weak, visibility("hidden")));
extern const Elf64_Rela __rela_iplt_end[] __attribute__((weak, visibility("hidden")));

void dnr_pdf_start(int argc, char** argv) {
  environ = argv + argc + 1;
  if (argc > 0) __progname = argv[0];
  // functions like memcpy, which are there for several kinds of processors
  unsigned a, b, c, d, more_b = 0, more_c = 0, e, f;
  __cpuid(1, a, b, c, d);
  if (__get_cpuid_max(0, nullptr) >= 7) __cpuid_count(7, 0, e, more_b, more_c, f);
  using Choose = Elf64_Addr (*)(unsigned, unsigned, unsigned, unsigned);
  for (const Elf64_Rela* r = __rela_iplt_start; r < __rela_iplt_end; r++)
    if (ELF64_R_TYPE(r->r_info) == R_X86_64_IRELATIVE)
      *reinterpret_cast<Elf64_Addr*>(r->r_offset) = reinterpret_cast<Choose>(r->r_addend)(d, c, more_b, more_c);
  _init_tls();
  _libpthread_init(nullptr);
  exit(deep_main());
}
#else
void dnr_pdf_start(int, char**) { exit(deep_main()); }
#endif
}
