// Sound for the music player of dn on Windows, macOS and FreeBSD, called by ../office/src/out.rs.
// Linux has ../office/src/pulse.rs.
//
// All of them take pairs of floats, about two seconds ahead, and nothing here waits. The one thread
// of the engine calls everything; only macOS gives buffers back from a thread of its own.
#ifndef __linux__
#include <stdint.h>
#include <string.h>

#include <algorithm>
#include <atomic>
#include <type_traits>
#include <vector>

#ifdef _WIN32
#include <windows.h>

#include <mmsystem.h>
#ifndef WAVE_FORMAT_IEEE_FLOAT
#define WAVE_FORMAT_IEEE_FLOAT 3
#endif
#elif defined(__APPLE__)
#include <dlfcn.h>
#include <time.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/soundcard.h>
#include <unistd.h>
#endif

namespace {
int rate;
bool lost;
constexpr const char* kNone = "there is no sound device";

#ifndef __FreeBSD__
// Pieces of 1/20 second, 40 of them
constexpr int kPieces = 40;
int piece;  // pairs in one

// What is even to the ear is not to the numbers
float loudness(float v) { return v * v * v; }
#endif
}  // namespace

#ifdef _WIN32
// The old way, which every Windows has. It follows when somebody chooses another device.
namespace {
#define WAVE(name) decltype(&name) p_##name
WAVE(waveOutOpen);
WAVE(waveOutClose);
WAVE(waveOutPrepareHeader);
WAVE(waveOutUnprepareHeader);
WAVE(waveOutWrite);
WAVE(waveOutPause);
WAVE(waveOutRestart);
WAVE(waveOutReset);
WAVE(waveOutGetPosition);
WAVE(waveOutSetVolume);

HWAVEOUT device;
WAVEHDR heads[kPieces];
float* data;
int turn;  // the piece that is filled next
DWORD sent, base;

bool load() {
  static bool good = [] {
    HMODULE dll = LoadLibraryA("winmm.dll");
    if (!dll) return false;
#define GET(name) (p_##name = reinterpret_cast<decltype(p_##name)>(reinterpret_cast<void*>(GetProcAddress(dll, #name))))
    return GET(waveOutOpen) && GET(waveOutClose) && GET(waveOutPrepareHeader) && GET(waveOutUnprepareHeader) && GET(waveOutWrite) &&
           GET(waveOutPause) && GET(waveOutRestart) && GET(waveOutReset) && GET(waveOutGetPosition) && GET(waveOutSetVolume);
  }();
  return good;
}

DWORD place() {
  MMTIME t;
  memset(&t, 0, sizeof t);
  t.wType = TIME_SAMPLES;
  if (p_waveOutGetPosition(device, &t, sizeof t)) {
    lost = true;
    return sent;
  }
  if (t.wType == TIME_BYTES) return t.u.cb / 8;
  if (t.wType == TIME_MS) return static_cast<DWORD>(static_cast<uint64_t>(t.u.ms) * rate / 1000);
  return t.u.sample;
}
}  // namespace

extern "C" {
const char* dnr_sound_open(int hz) {
  if (!load()) return kNone;
  WAVEFORMATEX f;
  memset(&f, 0, sizeof f);
  f.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
  f.nChannels = 2;
  f.nSamplesPerSec = hz;
  f.wBitsPerSample = 32;
  f.nBlockAlign = 8;
  f.nAvgBytesPerSec = hz * 8;
  if (p_waveOutOpen(&device, WAVE_MAPPER, &f, 0, 0, CALLBACK_NULL)) return kNone;
  rate = hz;
  piece = hz / 20;
  data = new float[static_cast<size_t>(piece) * 2 * kPieces]();
  memset(heads, 0, sizeof heads);
  for (int i = 0; i < kPieces; i++) {
    heads[i].lpData = reinterpret_cast<LPSTR>(&data[static_cast<size_t>(i) * piece * 2]);
    heads[i].dwBufferLength = piece * 8;
    p_waveOutPrepareHeader(device, &heads[i], sizeof heads[i]);
  }
  turn = 0;
  sent = base = 0;
  lost = false;
  return nullptr;
}
int dnr_sound_room() { return heads[turn].dwFlags & WHDR_INQUEUE ? 0 : piece; }
void dnr_sound_write(const float* sound, int pairs) {
  WAVEHDR& h = heads[turn];
  if (pairs <= 0 || pairs > piece || h.dwFlags & WHDR_INQUEUE) return;
  memcpy(h.lpData, sound, static_cast<size_t>(pairs) * 8);
  h.dwBufferLength = pairs * 8;
  h.dwFlags &= ~WHDR_DONE;
  if (p_waveOutWrite(device, &h, sizeof h)) {
    lost = true;
    return;
  }
  sent += pairs;
  turn = (turn + 1) % kPieces;
}
double dnr_sound_waiting() {
  // the count starts anew after 2^32, which is why this is a difference
  int32_t left = static_cast<int32_t>(sent - (place() - base));
  return std::max(0, left);
}
int dnr_sound_pause(int on) {
  (on ? p_waveOutPause : p_waveOutRestart)(device);
  return 1;
}
void dnr_sound_flush() {
  p_waveOutReset(device);
  sent = 0;
  base = place();
}
void dnr_sound_volume(float v) {
  DWORD n = static_cast<DWORD>(loudness(v) * 65535 + 0.5f);
  p_waveOutSetVolume(device, n | n << 16);
}
int dnr_sound_lost() { return lost; }
void dnr_sound_close() {
  p_waveOutReset(device);
  for (auto& h : heads) p_waveOutUnprepareHeader(device, &h, sizeof h);
  p_waveOutClose(device);
  delete[] data;
}
}

#elif defined(__APPLE__)
// An Audio Queue. The headers of Apple are not there when this is built on Linux, so what is needed
// of them stands here, and the framework is looked up when it is used.
namespace {
struct Format {
  double rate;
  uint32_t kind, flags, packet_bytes, packet_frames, frame_bytes, channels, bits, reserved;
};
struct Buffer {
  const uint32_t capacity;
  void* const data;
  uint32_t size;
  void* user;
  const uint32_t packets;
  void* const descriptions;
  uint32_t count;
};
struct Queue;
using Done = void (*)(void*, Queue*, Buffer*);

int32_t (*NewOutput)(const Format*, Done, void*, void* loop, const void* mode, uint32_t flags, Queue**);
int32_t (*AllocateBuffer)(Queue*, uint32_t, Buffer**);
int32_t (*EnqueueBuffer)(Queue*, Buffer*, uint32_t, const void*);
int32_t (*Start)(Queue*, const void*);
int32_t (*Pause)(Queue*);
int32_t (*Reset)(Queue*);
int32_t (*Dispose)(Queue*, unsigned char now);
int32_t (*SetParameter)(Queue*, uint32_t, float);

Queue* queue;
Buffer* buffers[kPieces];
int lengths[kPieces];
std::atomic<uint32_t> done;  // pieces that were given back, all in turn
uint32_t given;
bool running, paused;
double since;  // when the oldest piece that is out began, or how much of it was heard before a pause
uint32_t seen;

double now() {
  timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

void back(void*, Queue*, Buffer*) { done++; }

bool load() {
  static bool good = [] {
    void* lib = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY);
    if (!lib) return false;
    auto get = [&](auto& f, const char* name) { return (f = reinterpret_cast<std::remove_reference_t<decltype(f)>>(dlsym(lib, name))) != nullptr; };
    return get(NewOutput, "AudioQueueNewOutput") && get(AllocateBuffer, "AudioQueueAllocateBuffer") && get(EnqueueBuffer, "AudioQueueEnqueueBuffer") &&
           get(Start, "AudioQueueStart") && get(Pause, "AudioQueuePause") && get(Reset, "AudioQueueReset") && get(Dispose, "AudioQueueDispose") &&
           get(SetParameter, "AudioQueueSetParameter");
  }();
  return good;
}

// Counts the time from the last piece that came back
void look() {
  uint32_t d = done;
  if (d != seen) {
    seen = d;
    since = now();
  }
}
}  // namespace

extern "C" {
const char* dnr_sound_open(int hz) {
  if (!load()) return kNone;
  Format f = {double(hz), 0x6C70636D /* lpcm */, 1 | 8 /* float, packed */, 8, 1, 8, 2, 32, 0};
  if (NewOutput(&f, back, nullptr, nullptr, nullptr, 0, &queue)) return kNone;
  rate = hz;
  piece = hz / 20;
  for (auto& b : buffers)
    if (AllocateBuffer(queue, piece * 8, &b)) {
      Dispose(queue, 1);
      return kNone;
    }
  done = given = seen = 0;
  running = paused = lost = false;
  return nullptr;
}
int dnr_sound_room() { return given - done < kPieces ? piece : 0; }
void dnr_sound_write(const float* sound, int pairs) {
  if (pairs <= 0 || pairs > piece || given - done >= kPieces) return;
  look();
  if (given == seen) since = now();
  Buffer* b = buffers[given % kPieces];
  memcpy(b->data, sound, size_t(pairs) * 8);
  b->size = pairs * 8;
  lengths[given % kPieces] = pairs;
  if (EnqueueBuffer(queue, b, 0, nullptr)) {
    lost = true;
    return;
  }
  given++;
  if (!running && !paused) {
    if (Start(queue, nullptr)) lost = true;
    running = true;
    since = now();
  }
}
double dnr_sound_waiting() {
  if (!paused) look();
  double left = 0;
  for (uint32_t i = seen; i != given; i++) left += lengths[i % kPieces];
  if (seen != given) left -= std::min((paused ? since : now() - since) * rate, double(lengths[seen % kPieces]));
  return std::max(0.0, left);
}
int dnr_sound_pause(int on) {
  if (bool(on) == paused) return 1;
  look();
  since = now() - since;  // from a time to a length and back
  paused = on;
  if (on) {
    Pause(queue);
  } else if (running || given != seen) {
    // also when it is empty after a flush: what is written next starts nothing that runs already
    if (Start(queue, nullptr)) lost = true;
    running = true;
  }
  return 1;
}
void dnr_sound_flush() {
  // every piece comes back before this returns
  Reset(queue);
  seen = given = done;
  since = paused ? 0 : now();
}
void dnr_sound_volume(float v) { SetParameter(queue, 1, loudness(v)); }
int dnr_sound_lost() { return lost; }
void dnr_sound_close() { Dispose(queue, 1); }
}

#else
// The device of FreeBSD. The kernel mixes what several programs play, and changes the rate.
namespace {
int device = -1;
}

extern "C" {
const char* dnr_sound_open(int hz) {
  device = open("/dev/dsp", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
  if (device < 0) return errno == EBUSY ? "another program uses the sound device" : errno == EACCES ? "you may not use the sound device" : kNone;
  int pieces = 32 << 16 | 13, format = AFMT_S32_NE, channels = 2, speed = hz;  // 32 of 8 KB
  ioctl(device, SNDCTL_DSP_SETFRAGMENT, &pieces);
  if (ioctl(device, SNDCTL_DSP_SETFMT, &format) || format != AFMT_S32_NE || ioctl(device, SNDCTL_DSP_CHANNELS, &channels) || channels != 2 ||
      ioctl(device, SNDCTL_DSP_SPEED, &speed) || speed < hz - hz / 50 || speed > hz + hz / 50) {
    close(device);
    return "the sound device cannot play this";
  }
  rate = hz;
  lost = false;
  return nullptr;
}
int dnr_sound_room() {
  audio_buf_info i;
  if (ioctl(device, SNDCTL_DSP_GETOSPACE, &i)) {
    lost = true;
    return 0;
  }
  return std::min(i.bytes / 8, 4096);
}
void dnr_sound_write(const float* sound, int pairs) {
  std::vector<int32_t> v(static_cast<size_t>(pairs) * 2);
  for (size_t i = 0; i < v.size(); i++) v[i] = static_cast<int32_t>(sound[i] * 2147483520.0f);
  const char* p = reinterpret_cast<const char*>(v.data());
  for (size_t left = v.size() * 4; left;) {
    ssize_t n = write(device, p, left);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) {
      if (errno != EAGAIN) lost = true;
      return;
    }
    p += n;
    left -= n;
  }
}
double dnr_sound_waiting() {
  int bytes = 0;
  if (ioctl(device, SNDCTL_DSP_GETODELAY, &bytes)) lost = true;
  return bytes / 8;
}
int dnr_sound_pause(int on) { return !on; }
void dnr_sound_flush() { ioctl(device, SNDCTL_DSP_RESET, nullptr); }
void dnr_sound_volume(float v) {
  int n = static_cast<int>(v * 100 + 0.5f);
  n |= n << 8;
  ioctl(device, SNDCTL_DSP_SETPLAYVOL, &n);
}
int dnr_sound_lost() { return lost; }
void dnr_sound_close() { close(device); }
}
#endif
#endif  // __linux__