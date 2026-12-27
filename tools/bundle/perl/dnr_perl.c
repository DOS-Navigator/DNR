/* ExifTool inside dn: Perl is linked in, and its modules come from the memory of dn.
 *
 * build.py puts this file behind perlmain.c, the main program of Perl, whose main
 * function is called perl_main then, and which calls dnr_names. */

/* What dn carries for this tool: entries of
 *   2 bytes  length of the name, then the name
 *   4 bytes  length of the file
 *   4 bytes  length of what follows, the file compressed as zlib does */
static const unsigned char *dnr_data;
static size_t dnr_size;

int dnr_inflate(const void *from, size_t n, void *into, size_t m);	/* in tools.rs */

static STRLEN
dnr_number(const unsigned char *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (STRLEN)p[3] << 24;
}

/* The compressed file and its length, or NULL. The first number is the length of the file. */
static const unsigned char *
dnr_find(const char *folder, const char *name, STRLEN length, STRLEN *size, STRLEN *packed)
{
	const unsigned char *p = dnr_data, *end = dnr_data + dnr_size;
	STRLEN first = strlen(folder);

	while (end - p >= 10) {
		STRLEN n = p[0] | p[1] << 8;
		const unsigned char *at = p + 2, *file = at + n + 8;

		*size = dnr_number(at + n);
		*packed = dnr_number(at + n + 4);
		if (n == first + length && !memcmp(at, folder, first) && !memcmp(at + first, name, length))
			return file;
		p = file + *packed;
	}
	return NULL;
}

/* DNR::file(NAME) is what is in a file, or undef */
static
XS(dnr_perl_file)
{
	dXSARGS;
	STRLEN length, size, packed;
	const char *name;
	const unsigned char *found;
	SV *text;

	if (items != 1) croak("DNR::file(NAME)");
	name = SvPV(ST(0), length);
	found = dnr_find("perllib/", name, length, &size, &packed);
	if (!found) found = dnr_find("lib/", name, length, &size, &packed);
	if (!found) found = dnr_find("", name, length, &size, &packed);
	if (!found) XSRETURN_UNDEF;
	text = sv_2mortal(newSV(size + 1));
	if (!dnr_inflate(found, packed, SvPVX(text), size)) croak("%s is damaged", name);
	SvPVX(text)[size] = 0;
	SvCUR_set(text, size);
	SvPOK_only(text);
	ST(0) = text;
	XSRETURN(1);
}

#ifdef WIN32
/* For API.pm. A handle is a number, and the rest are texts that are changed, or 0. */
static const struct {
	const char *name;
	FARPROC run;
} dnr_calls[] = {
	{ "SetFileTime", (FARPROC)SetFileTime },
	{ "GetFileTime", (FARPROC)GetFileTime },
	{ "GetFullPathNameW", (FARPROC)GetFullPathNameW },
	{ "CreateDirectoryW", (FARPROC)CreateDirectoryW },
	{ NULL, NULL }
};

static FARPROC
dnr_call_named(const char *name)
{
	int i;

	for (i = 0; dnr_calls[i].name; i++)
		if (!strcmp(dnr_calls[i].name, name)) return dnr_calls[i].run;
	return NULL;
}

static
XS(dnr_perl_can_call)
{
	dXSARGS;

	if (items != 1) croak("DNR::can_call(NAME)");
	ST(0) = boolSV(dnr_call_named(SvPV_nolen(ST(0))) != NULL);
	XSRETURN(1);
}

static void *
dnr_pointer(pTHX_ SV *sv)
{
	STRLEN n;
	char *p;

	if (!SvPOK(sv)) return NULL;
	/* ExifTool leaves it to Win32::API to end a text in UTF-16 */
	SvPV_force(sv, n);
	p = SvGROW(sv, n + 4);
	p[n] = p[n + 1] = p[n + 2] = 0;
	return p;
}

static
XS(dnr_perl_call)
{
	dXSARGS;
	const char *name = items ? SvPV_nolen(ST(0)) : "";
	FARPROC f = dnr_call_named(name);
	IV got;

	if (!f || items < (*name == 'C' ? 3 : 5)) croak("DNR::call(NAME, ...)");
	if (*name == 'C')
		got = CreateDirectoryW(dnr_pointer(aTHX_ ST(1)), NULL);
	else if (name[3] == 'F' && name[4] == 'u')
		got = GetFullPathNameW(dnr_pointer(aTHX_ ST(1)), SvUV(ST(2)), dnr_pointer(aTHX_ ST(3)), NULL);
	else
		got = ((BOOL (WINAPI *)(HANDLE, void *, void *, void *))f)(INT2PTR(HANDLE, SvIV(ST(1))),
			dnr_pointer(aTHX_ ST(2)), dnr_pointer(aTHX_ ST(3)), dnr_pointer(aTHX_ ST(4)));
	ST(0) = sv_2mortal(newSViv(got));
	XSRETURN(1);
}
#endif

#ifdef WIN32
/* The module Win32 would bring two more DLLs for these, which ExifTool never asks for */
unsigned long __stdcall NetWkstaGetInfo(void *server, unsigned long level, void *into) { return 50; }
unsigned long __stdcall NetApiBufferFree(void *p) { return 0; }
int __stdcall CreateEnvironmentBlock(void *into, void *token, int inherit) { return 0; }
int __stdcall DestroyEnvironmentBlock(void *p) { return 0; }
#endif

static void
dnr_names(pTHX)
{
	newXS("DNR::file", dnr_perl_file, __FILE__);
#ifdef WIN32
	newXS("DNR::can_call", dnr_perl_can_call, __FILE__);
	newXS("DNR::call", dnr_perl_call, __FILE__);
#endif
}

/* No module is looked for on the disk. The paths that messages show cannot be there: Windows
 * has no such name, and elsewhere only the administrator could make one. */
static char dnr_start[] =
	"BEGIN { @INC = (sub {"
	"  my $text = DNR::file($_[1]);"
	"  return unless defined $text;"
	"  $INC{$_[1]} = \"/dnr:/$_[1]\";"
	"  return \\$text;"
	"}) }"
	"$0 = 'exiftool';"
	"do 'exiftool';"
	"die $@ if $@;";

int
dnr_perl_run(int count, char **values, const void *data, size_t size)
{
	static char f[] = "-f", e[] = "-e", end[] = "--";
	char **all = malloc((count + 6) * sizeof(*all));
	int i, n = 0;

	if (!all) return 1;
	dnr_data = data;
	dnr_size = size;
	/* these are for the Perl of the system */
#ifdef WIN32
	_putenv("PERL5OPT=");
	_putenv("PERL5LIB=");
	_putenv("PERL5DB=");
#else
	unsetenv("PERL5OPT");
	unsetenv("PERL5LIB");
	unsetenv("PERL5DB");
#endif
	all[n++] = values[0];
	all[n++] = f;	/* no customisation of the system */
	all[n++] = e;
	all[n++] = dnr_start;
	all[n++] = end;
	for (i = 1; i < count; i++) all[n++] = values[i];
	all[n] = NULL;
#ifdef NO_ENV_ARRAY_IN_MAIN
	return perl_main(n, all);
#else
	return perl_main(n, all, environ);
#endif
}
