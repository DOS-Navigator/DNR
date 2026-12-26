// Parts of PDFium and Abseil that dn does without.
//
// PDFium shortens the fonts of new text when it saves, with HarfBuzz. dn never adds
// text to a document, so there is nothing to shorten, and HarfBuzz stays out.
#include "core/fpdfapi/edit/cpdf_fontsubsetter.h"

#include "core/fpdfapi/page/cpdf_page.h"
#include "core/fpdfapi/parser/cpdf_dictionary.h"
#include "core/fpdfapi/parser/cpdf_document.h"
#include "core/fpdfapi/parser/cpdf_object.h"
#include "core/fpdfapi/parser/cpdf_stream.h"

CPDF_FontSubsetter::CPDF_FontSubsetter(CPDF_Document* doc) : doc_(doc) {}
CPDF_FontSubsetter::~CPDF_FontSubsetter() = default;
CPDF_FontSubsetter::SubsetCandidate::SubsetCandidate() = default;
CPDF_FontSubsetter::SubsetCandidate::~SubsetCandidate() = default;

std::map<uint32_t, RetainPtr<const CPDF_Object>> CPDF_FontSubsetter::GenerateObjectOverrides(pdfium::span<const uint32_t>) {
  return {};
}
// Abseil can count what its hash tables do. That is switched off, and only this name is left of it.
#include "absl/container/internal/hashtablez_sampler.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace container_internal {
HashtablezInfoHandle ForcedTrySample(const HashtableTypeInfo&) { return HashtablezInfoHandle{nullptr}; }
}  // namespace container_internal
ABSL_NAMESPACE_END
}  // namespace absl

// ICU folds the case of whole texts with a string class that is not needed otherwise.
// PDFium only asks about single characters.
#include <stdlib.h>

#include "unicode/unistr.h"

U_NAMESPACE_BEGIN
UnicodeString& UnicodeString::setTo(UBool, ConstChar16Ptr, int32_t) { abort(); }
U_NAMESPACE_END

#if defined(__linux__)
// usually in the start code of programs, which is not used here
extern "C" __attribute__((visibility("hidden"))) void* __dso_handle;
void* __dso_handle = nullptr;
#endif
#if defined(_WIN32)
// The C++ library keeps this for each thread. There is only one, see pdf.py.
extern "C" void* __cxa_get_globals() {
  static void* globals[4];
  return globals;
}
extern "C" void* __cxa_get_globals_fast() { return __cxa_get_globals(); }
#endif
