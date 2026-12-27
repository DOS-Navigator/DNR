// Rust's standard library lets threads wait for each other with functions that Windows has since
// version 8. A program that names them does not even start on Windows 7, so they are looked up.
#ifdef _WIN32
#include <windows.h>

using Wait = BOOL(WINAPI*)(volatile void*, void*, SIZE_T, DWORD);
using Wake = void(WINAPI*)(void*);

static FARPROC look(const char* name) {
  return GetProcAddress(GetModuleHandleA("kernelbase.dll"), name);
}

extern "C" {
// Who calls this looks again at the value and at the clock, so it may come back too early.
BOOL WINAPI WaitOnAddress(volatile void* at, void* old, SIZE_T size, DWORD ms) {
  static Wait volatile wait;
  if (!wait) wait = reinterpret_cast<Wait>(look("WaitOnAddress"));
  if (wait) return wait(at, old, size, ms);
  Sleep(ms ? 1 : 0);
  return TRUE;
}
void WINAPI WakeByAddressSingle(void* at) {
  static Wake volatile wake;
  if (!wake) wake = reinterpret_cast<Wake>(look("WakeByAddressSingle"));
  if (wake) wake(at);
}
void WINAPI WakeByAddressAll(void* at) {
  static Wake volatile wake;
  if (!wake) wake = reinterpret_cast<Wake>(look("WakeByAddressAll"));
  if (wake) wake(at);
}
}
#endif
