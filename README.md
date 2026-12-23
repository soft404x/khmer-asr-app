# vts_asr_mobile

VTS ASR records one numeric stock code at a time in Khmer on Android. The local [vts_asr](../vts_asr) API on your Mac runs speech recognition. Both recording modes need the API.

## Connect Android to the local API

Start both terminals in `vts_asr_mobile`, with `vts_asr` in the same parent directory. You need Flutter, Android platform tools (`adb`), and a trusted Android phone with USB debugging enabled or a running Android emulator. For a fresh API checkout, complete the setup below first.

### 1. Start the API in terminal 1

```sh
cd ../vts_asr
MODEL_ROOT="$PWD/../vts_asr_mobile" PORT=3210 npm start
```

Keep this terminal open. Set `MODEL_ROOT` on every start because the server's default still points to the old project folder. It needs the mobile project root, including both `local-models` and `assets`.

### 2. Check the API and connect in terminal 2

```sh
curl -fsS http://127.0.0.1:3210/health
```

Expect `{"service":"khmer-stock-asr"}`. If this fails, check terminal 1 before continuing.

Connect the phone by USB and approve the debugging prompt, or start your emulator. With one Android target connected, run these commands.

```sh
flutter devices
printf 'Android device ID: '
read -r DEVICE_ID
adb -s "$DEVICE_ID" reverse tcp:3210 tcp:3210
flutter pub get
flutter run -d "$DEVICE_ID"
```

At the prompt, enter the Android ID shown by `flutter devices`. Use the same terminal for cleanup.

ADB forwards port 3210 on Android to port 3210 on the Mac. The default in [lib/api.dart](lib/api.dart) already matches this setup. Keep the server on loopback. No Wi-Fi address or Dart configuration change is needed.

### 3. Check transcription

Select **Live**, tap **Start speaking**, allow microphone access, say one sample stock code in Khmer, and tap **Stop**. Look for a final result. Recordings stop automatically after 16 seconds. Use synthetic examples because debug logs can include transcripts.

- **Live** streams audio to `ws://127.0.0.1:3210/v1/live` and can show partial results.
- **Record & send** uploads the finished recording to `POST /v1/transcribe` on the same server.

When finished, stop the API with Ctrl+C and run `adb -s "$DEVICE_ID" reverse --remove tcp:3210` for the selected device.

## Troubleshooting

- **Cannot reach the API** — Check the Mac health endpoint, then run `adb -s "$DEVICE_ID" reverse --list` and repeat the forwarding command after reconnecting the device. If the Mac uses port 3211, use `adb -s "$DEVICE_ID" reverse tcp:3210 tcp:3211` and check health on 3211.
- **HTTP 403 or WebSocket rejection** — The app sends no authorization header. These instructions assume a local development server without `ASR_KEY`. Keep server secrets out of the app.
- **Model verification failed or file missing** — Check `MODEL_ROOT` and all three files below. The API verifies their checksums at startup.

## First-time API setup on macOS

Install Xcode Command Line Tools and Node.js 26.15.1 or later within Node 26. From `vts_asr_mobile`, prepare the API dependencies and native runtime once.

```sh
(
  cd ../vts_asr &&
  node scripts/check-lock.js &&
  npm ci --ignore-scripts --no-audit &&
  npm run prepare:runtime
)
```

### Model files

After accepting the [publisher's preview terms](https://huggingface.co/muyleanging/Sota-ASR-Khmer-26M-ONNX), download the two original files from the [pinned v1 mobile export](https://huggingface.co/muyleanging/Sota-ASR-Khmer-26M-ONNX/tree/02e1a5cf7026930757f605c83bdee7813b89f930/v1/sherpa-onnx) into this project.

- `local-models/sota-v1/model.int8.onnx`
- `local-models/sota-v1/tokens.txt`

Also confirm that `assets/vad/silero_vad.onnx` is present in the mobile project. Keep the preview files private and confirm redistribution rights with the publisher before sharing them.
