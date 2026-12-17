// 48 kHz stereo signed PCM from the Android playback-capture service.
// Keep WASAPI on one COM thread and bound the queue when a Wi-Fi packet burst arrives.
#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstddef>
#include <deque>
#include <mutex>
#include <thread>
using Microsoft::WRL::ComPtr;

namespace {
std::mutex guard;
std::deque<BYTE> pending;
std::atomic<bool> running{false};
std::atomic<int> status{0};
int target = 3840;
std::thread worker;

void Play() {
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> speaker;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioRenderClient> render;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
        CLSCTX_ALL, IID_PPV_ARGS(&devices))) ||
      FAILED(devices->GetDefaultAudioEndpoint(eRender, eConsole, &speaker)) ||
      FAILED(speaker->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
        reinterpret_cast<void**>(client.GetAddressOf())))) return;
  WAVEFORMATEX format = { WAVE_FORMAT_PCM, 2, 48000, 192000, 4, 16, 0 };
  if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED,
        AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
        300000, 0, &format, nullptr))) return;
  UINT32 capacity = 0;
  if (FAILED(client->GetBufferSize(&capacity)) ||
      FAILED(client->GetService(IID_PPV_ARGS(&render))) ||
      FAILED(client->Start())) return;
  status = 1;
  bool primed = false;
  while (running) {
    std::this_thread::sleep_for(std::chrono::milliseconds(2));
    UINT32 used = 0;
    if (FAILED(client->GetCurrentPadding(&used))) break;
    std::lock_guard<std::mutex> lock(guard);
    if (!primed && pending.size() < static_cast<size_t>(target)) continue;
    const UINT32 frames = std::min(capacity-used, static_cast<UINT32>(pending.size()/4));
    if (!frames) {
      if (!used) primed = false;
      continue;
    }
    BYTE* dest = nullptr;
    if (FAILED(render->GetBuffer(frames, &dest))) break;
    const size_t byte_count = static_cast<size_t>(frames) * 4;
    for (size_t i = 0; i < byte_count; ++i) {
      dest[i] = pending[i];
    }
    pending.erase(pending.begin(),
                  pending.begin() + static_cast<std::ptrdiff_t>(byte_count));
    if (FAILED(render->ReleaseBuffer(frames, 0))) break;
    primed = true;
  }
  client->Stop();
}
void Stop() {
  running=false;
  if (worker.joinable()) worker.join();
  pending.clear();
  status=0;
}
struct Shutdown { ~Shutdown() { Stop(); } } shutdown;
}
extern "C" __declspec(dllexport) int FlylinkAudio(const BYTE* bytes, int length, int buffer_ms) {
  if (length==0) {Stop(); return 0;}
  if (!bytes || length<0 || length>16384 || length%4) return -1;
  if (!running) {
    running=true;
    target=std::clamp(buffer_ms,10,100)*192;
    worker=std::thread([] {
      if (SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
        Play();
        CoUninitialize();
      }
      if (running) status=-1;
    });
  }
  std::lock_guard<std::mutex> lock(guard);
  pending.insert(pending.end(),bytes,bytes+length);
  const size_t limit=static_cast<size_t>(target)+7680;
  if (pending.size()>limit) {
    pending.erase(pending.begin(),
                  pending.end()-static_cast<std::ptrdiff_t>(target));
  }
  return status.load();
}
