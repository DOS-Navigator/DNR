"""Apple's libraries that dn uses besides libSystem. ld.py calls it.

The encryption for mail and web pages asks macOS whether it trusts a certificate. Zig has no stubs for these two,
so here are their names. One that is missing here is reported when dn is linked, so add it. Every Mac has them. They
are linked weakly: SecTrustEvaluateWithError came with macOS 10.14, and dn still starts on 10.13.
"""
FRAMEWORKS = {
    "CoreFoundation": """CFArrayCreate CFArrayGetCount CFArrayGetValueAtIndex CFDataCreate CFDataGetBytePtr
        CFDataGetLength CFDateCreate CFDictionaryGetValueIfPresent CFEqual CFErrorCopyDescription CFErrorGetCode
        CFNumberGetValue CFRelease CFRetain CFStringCreateWithBytes CFStringCreateWithBytesNoCopy CFStringGetBytes
        CFStringGetCStringPtr CFStringGetLength CFTimeZoneCopySystem CFTimeZoneGetName CFTimeZoneResetSystem
        kCFAbsoluteTimeIntervalSince1970 kCFAllocatorDefault kCFAllocatorNull kCFTypeArrayCallBacks""",
    "Security": """SecCertificateCopyData SecCertificateCopySubjectSummary SecCertificateCreateWithData
        SecCopyErrorMessageString SecPolicyCreateSSL SecTrustCreateWithCertificates SecTrustEvaluateWithError
        SecTrustSetAnchorCertificates SecTrustSetAnchorCertificatesOnly SecTrustSetOCSPResponse SecTrustSetVerifyDate
        SecTrustSettingsCopyCertificates SecTrustSettingsCopyTrustSettings""",
}
PATH = "/System/Library/Frameworks/{0}.framework/Versions/A/{0}"
PATHS = tuple(PATH.format(name) for name in FRAMEWORKS)

TBD = """--- !tapi-tbd
tbd-version: 4
targets: [ x86_64-macos, arm64-macos ]
install-name: '%s'
exports:
  - targets: [ x86_64-macos, arm64-macos ]
    symbols: [ %s ]
...
"""


def write(folder):
    """Writes the stubs and returns what to tell the linker"""
    args = [f"-F{folder}"]
    for name, symbols in FRAMEWORKS.items():
        d = folder / f"{name}.framework"
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{name}.tbd").write_text(TBD % (PATH.format(name), ", ".join("_" + s for s in symbols.split())))
        args += ["-weak_framework", name]
    return args