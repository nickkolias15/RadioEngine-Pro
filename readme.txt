**RadioEngine Pro** is a lightweight, high-performance 24/7 radio automation and live broadcast studio built for Windows 64-bit using Free Pascal / Lazarus and the Un4seen BASS audio ecosystem.

Designed for stability, low CPU overhead, and broadcast-grade audio routing, it combines dual-deck mixing, automated rotation scheduling, VST2 DSP processing, and direct Icecast/Shoutcast streaming in a single native executable.

---

## Key Features

### Broadcast Audio Engine (`uBroadcastDSP`)
* **32-Bit Floating-Point Master Mixer:** Powered by `bassmix.dll` with high-precision sample rate conversion.
* **Pro Audio Driver Support:** Native support for **Standard WASAPI/DirectSound**, **WASAPI Exclusive** (`basswasapi.dll`), and **ASIO** (`bassasio.dll`) with automatic safe fallback.
* **VST2 Effect Hosting:** Load 64-bit VST2 DSP plugins (compressors, limiters, stereo enhancers like Stereo Tool) directly onto the Master Bus with an embedded GUI editor (`bass_vst.dll`).
* **Multi-Format Playback:** Native support for MP3, WAV, OGG, FLAC (`bassflac.dll`), AAC/M4A (`bass_aac.dll`), and WMA (`basswma.dll`).

### Live Streaming & Logging (`uBroadcast`)
* **Built-in Encoder & Broadcaster:** Stream directly to **Icecast 2** or **Shoutcast v1/v2** servers (`bassenc.dll` + `lame.exe`) at 96–320 kbps MP3.
* **Smart RDS / Metadata Filtering:** Automatically pushes song titles to the stream server and `nowplaying.txt` while suppressing metadata during jingles, sweepers, and commercial breaks.
* **Automated Daily Aircheck Logs:** Generates daily timestamped broadcast logs (`logs\YYYY-MM-DD.txt`) separating music, jingles, and ad/time events.

### 24/7 Automation & Database (`uAutomation`, `uDatabase`)
* **SQLite Media Library:** Fast indexing with automatic ID3/FLAC/M4A metadata extraction and Auto-Cue detection.
* **Rotation & Clockwheel Generator:** Automated playlist generation with artist/title separation rules, jingle insertion, and timed commercial/time-announcement events.

---

## 🏗️ Project Architecture

```text
RadioEnginePro/
├── project1.lpr          # Main application entry point
├── project1.lpi          # Lazarus project configuration
├── unit1.pas / .lfm      # Main dual-deck UI, transport, & automation loop
├── udatabase.pas         # SQLite library management, tag reading & auto-cue
├── uautomation.pas       # Rotation rules, clockwheels & 24/7 event scheduler
├── ubroadcastdsp.pas     # 32-bit Master Mixer, WASAPI/ASIO & VST2 host
├── ubroadcast.pas        # Icecast/Shoutcast streaming, metadata & daily logs
├── usettings.pas         # Audio device, sample rate & engine configuration
└── bass.pas              # BASS audio library Pascal bindings
```

---

## Building from Source

### Prerequisites
1. **[Lazarus IDE](https://lazarus-ide.org)** (64-bit Windows) with Free Pascal Compiler (FPC).
2. **SQLite3** development/runtime library (`sqlite3.dll` 64-bit).

### Required Runtime Binaries (64-bit)
To run the compiled executable, place the following **64-bit** libraries in the same directory as `RadioEnginePro.exe` (available from [Un4seen Developments](https://un4seen.com)):
* `bass.dll` (Core audio engine)
* `bassmix.dll` (Master mixer)
* `bassenc.dll` & `lame.exe` (MP3 Icecast/Shoutcast streaming)
* `basswasapi.dll` & `bassasio.dll` (Low-latency pro audio drivers)
* `bass_vst.dll` (VST2 plugin host)
* `bassflac.dll`, `bass_aac.dll`, `basswma.dll` (Codec add-ons)
* `sqlite3.dll` (Database engine)

### Compile Steps
1. Clone this repository.
2. Open `project1.lpi` in **Lazarus**.
3. Go to **Run -> Build** (`Shift + F9`).
4. Copy the required 64-bit `.dll` files and `lame.exe` into the output folder and launch!

---

## License