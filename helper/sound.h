// Records the sound of one program (Windows calls it process loopback). Needs Windows 10 2004 or later.
#pragma once
constexpr int RATE = 48000;

struct LoopbackParams { int type; DWORD pid; int mode; };  // AUDIOCLIENT_ACTIVATION_PARAMS, missing from older SDKs

class Activation final : public IActivateAudioInterfaceCompletionHandler, public IAgileObject {
  LONG refs = 1;
public:
  HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  virtual ~Activation() { CloseHandle(done); }
  STDMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IActivateAudioInterfaceCompletionHandler))
      *out = static_cast<IActivateAudioInterfaceCompletionHandler*>(this);
    else if (id == __uuidof(IAgileObject)) *out = static_cast<IAgileObject*>(this);
    else { *out = nullptr; return E_NOINTERFACE; }
    AddRef(); return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&refs); }
  STDMETHODIMP_(ULONG) Release() override { LONG n = InterlockedDecrement(&refs); if (!n) delete this; return n; }
  STDMETHODIMP ActivateCompleted(IActivateAudioInterfaceAsyncOperation*) override { SetEvent(done); return S_OK; }
};

class Sound {
  Com<IAudioClient> client; Com<IAudioCaptureClient> reader;
public:
  bool running() const { return reader.p != nullptr; }
  void stop() { if (client.p) client->Stop(); reader.reset(); client.reset(); }

  HRESULT start(DWORD pid) {
    stop();
    using Activate = HRESULT(WINAPI*)(LPCWSTR, REFIID, PROPVARIANT*, IActivateAudioInterfaceCompletionHandler*, IActivateAudioInterfaceAsyncOperation**);
    auto activate = reinterpret_cast<Activate>(reinterpret_cast<void*>(GetProcAddress(LoadLibraryW(L"mmdevapi.dll"), "ActivateAudioInterfaceAsync")));
    if (!activate) return E_NOTIMPL;
    LoopbackParams params{1 /* process loopback */, pid, 0 /* this program and its children */};
    PROPVARIANT value{}; value.vt = VT_BLOB; value.blob.cbSize = sizeof params; value.blob.pBlobData = reinterpret_cast<BYTE*>(&params);
    Com<Activation> handler; handler.p = new Activation;
    Com<IActivateAudioInterfaceAsyncOperation> operation;
    HRESULT hr = activate(L"VAD\\Process_Loopback", __uuidof(IAudioClient), &value, handler.p, operation.out());
    if (FAILED(hr)) return hr;
    if (WaitForSingleObject(handler->done, 3000) != WAIT_OBJECT_0) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    HRESULT result = E_FAIL; Com<IUnknown> unknown;
    if (FAILED(hr = operation->GetActivateResult(&result, unknown.out()))) return hr;
    if (FAILED(result)) return result;
    if (FAILED(hr = unknown->QueryInterface(__uuidof(IAudioClient), client.outv()))) return hr;
    WAVEFORMATEX f{}; f.wFormatTag = WAVE_FORMAT_PCM; f.nChannels = 2; f.nSamplesPerSec = RATE;
    f.wBitsPerSample = 16; f.nBlockAlign = 4; f.nAvgBytesPerSec = RATE * 4;
    if (SUCCEEDED(hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, 5000000, 0, &f, nullptr)))
      if (SUCCEEDED(hr = client->GetService(__uuidof(IAudioCaptureClient), reader.outv())))
        hr = client->Start();
    if (FAILED(hr)) stop();
    return hr;
  }

  // Calls use(samples, frames) for everything that has arrived. samples is null for silence.
  template <class F> HRESULT read(F use) {
    UINT32 size = 0; HRESULT hr;
    while (SUCCEEDED(hr = reader->GetNextPacketSize(&size)) && size) {
      BYTE* data; UINT32 frames; DWORD flags;
      if (FAILED(hr = reader->GetBuffer(&data, &frames, &flags, nullptr, nullptr))) return hr;
      if (hr == AUDCLNT_S_BUFFER_EMPTY) break;
      use(flags & AUDCLNT_BUFFERFLAGS_SILENT ? nullptr : reinterpret_cast<const int16_t*>(data), int(frames));
      reader->ReleaseBuffer(frames);
    }
    return hr;
  }
};
