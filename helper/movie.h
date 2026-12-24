// Writes an MP4 with H.264 video and AAC sound, using the encoders that come with Windows and the graphics driver.
#pragma once

class Movie {
  Com<IMFSinkWriter> writer; DWORD video = 0, audio = 0;
  int width = 0, height = 0, fps = 0;

  static HRESULT sample(DWORD bytes, IMFSample** out, IMFMediaBuffer** buffer) {
    HRESULT hr = MFCreateMemoryBuffer(bytes, buffer);
    if (SUCCEEDED(hr)) hr = MFCreateSample(out);
    if (SUCCEEDED(hr)) hr = (*out)->AddBuffer(*buffer);
    if (SUCCEEDED(hr)) hr = (*buffer)->SetCurrentLength(bytes);
    return hr;
  }

public:
  bool open() const { return writer.p != nullptr; }

  HRESULT start(const wchar_t* path, int w, int h, int rate, bool sound, bool hardware) {
    width = w; height = h; fps = rate;
    HRESULT hr;
    Com<IMFAttributes> options;
    if (FAILED(hr = MFCreateAttributes(options.out(), 2))) return hr;
    options->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, hardware);
    options->SetUINT32(MF_SINK_WRITER_DISABLE_THROTTLING, TRUE);
    if (FAILED(hr = MFCreateSinkWriterFromURL(path, nullptr, options.p, writer.out()))) return hr;

    auto common = [&](IMFMediaType* type) {
      type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      type->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
      type->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
      type->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
      type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
      type->SetUINT64(MF_MT_FRAME_SIZE, UINT64(width) << 32 | UINT32(height));
      type->SetUINT64(MF_MT_FRAME_RATE, UINT64(fps) << 32 | 1);
      type->SetUINT64(MF_MT_PIXEL_ASPECT_RATIO, UINT64(1) << 32 | 1);
    };
    Com<IMFMediaType> out, in;
    MFCreateMediaType(out.out()); common(out.p);
    out->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
    out->SetUINT32(MF_MT_MPEG2_PROFILE, 100);  // High
    out->SetUINT32(MF_MT_AVG_BITRATE, UINT32(double(width) * height * fps * 0.2));  // 25 Mbit/s for 1080p60
    if (FAILED(hr = writer->AddStream(out.p, &video))) return fail(hr);
    MFCreateMediaType(in.out()); common(in.p);
    in->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
    in->SetUINT32(MF_MT_DEFAULT_STRIDE, width);
    if (FAILED(hr = writer->SetInputMediaType(video, in.p, nullptr))) return fail(hr);

    if (sound) {
      Com<IMFMediaType> aac, pcm;
      MFCreateMediaType(aac.out()); MFCreateMediaType(pcm.out());
      for (IMFMediaType* t : {aac.p, pcm.p}) {
        t->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        t->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        t->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, RATE);
        t->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
      }
      aac->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
      aac->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24000);  // 192 kbit/s
      pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
      pcm->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 4);
      pcm->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, RATE * 4);
      if (FAILED(hr = writer->AddStream(aac.p, &audio))) return fail(hr);
      if (FAILED(hr = writer->SetInputMediaType(audio, pcm.p, nullptr))) return fail(hr);
    }
    if (FAILED(hr = writer->BeginWriting())) return fail(hr);
    return S_OK;
  }
  HRESULT fail(HRESULT hr) { writer.reset(); return hr; }

  template <class F> HRESULT picture(int64_t index, F fill) {
    Com<IMFSample> s; Com<IMFMediaBuffer> buffer; BYTE* data;
    HRESULT hr = sample(DWORD(width * height * 3 / 2), s.out(), buffer.out());
    if (FAILED(hr) || FAILED(hr = buffer->Lock(&data, nullptr, nullptr))) return hr;
    fill(data);
    buffer->Unlock();
    const LONGLONG from = index * 10000000 / fps;
    s->SetSampleTime(from); s->SetSampleDuration((index + 1) * 10000000 / fps - from);
    return writer->WriteSample(video, s.p);
  }

  HRESULT sound(int64_t position, const int16_t* samples, int frames) {
    Com<IMFSample> s; Com<IMFMediaBuffer> buffer; BYTE* data;
    HRESULT hr = sample(DWORD(frames * 4), s.out(), buffer.out());
    if (FAILED(hr) || FAILED(hr = buffer->Lock(&data, nullptr, nullptr))) return hr;
    if (samples) memcpy(data, samples, size_t(frames) * 4); else memset(data, 0, size_t(frames) * 4);
    buffer->Unlock();
    s->SetSampleTime(position * 10000000 / RATE); s->SetSampleDuration(LONGLONG(frames) * 10000000 / RATE);
    return writer->WriteSample(audio, s.p);
  }

  HRESULT finish() { HRESULT hr = writer.p ? writer->Finalize() : S_OK; writer.reset(); return hr; }
};
