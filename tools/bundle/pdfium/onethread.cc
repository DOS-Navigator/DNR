// Rust's standard library lets threads wait for each other with functions that Windows has since
// version 8. The engine has one thread, which never waits, and these keep it going on Windows 7.
#ifdef _WIN32
extern "C" {
int __stdcall WaitOnAddress(void*, void*, __SIZE_TYPE__, unsigned long) { return 1; }
void __stdcall WakeByAddressSingle(void*) {}
void __stdcall WakeByAddressAll(void*) {}
}
#endif
