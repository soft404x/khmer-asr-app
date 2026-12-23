import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import 'api.dart';

enum Phase { ready, starting, recording, processing }

enum Mode { live, code, recorded }

class OfflinePage extends StatefulWidget {
  const OfflinePage({super.key});
  @override
  State<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends State<OfflinePage> with WidgetsBindingObserver {
  final recorder = AudioRecorder();
  LiveApi? api;
  Phase phase = Phase.ready;
  Mode mode = Mode.live;
  final recording16 = BytesBuilder(copy: false);
  Timer? timer;
  StreamSubscription<Uint8List>? stream;
  String? error;
  String draft = '';
  StockResult? result;
  int seconds = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> start() async {
    setState(() {
      phase = Phase.starting;
      error = null;
      result = null;
      draft = '';
    });
    final session = LiveApi(
      (text) {
        if (mounted && api != null) setState(() => draft = text);
      },
      () {
        if (mounted && phase == Phase.recording) finish(discard: true);
      },
      path: mode == Mode.code ? '/v1/code/live' : '/v1/live',
    );
    try {
      if (!await recorder.hasPermission()) {
        throw const _Message('Allow microphone access in Settings to record.');
      }
      if (mode != Mode.recorded) {
        try {
          await session.connect();
        } catch (_) {
          throw const _Message(
            'Cannot reach the API. Start it and run: adb reverse tcp:3210 tcp:3210',
          );
        }
      }
      if (!mounted) return session.close();
      recording16.clear();
      final samples = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          noiseSuppress: true,
          sampleRate: 16000,
          numChannels: 1,
          streamBufferSize: 3200, // 100 ms at 16 kHz, mono PCM16.
        ),
      );
      api = session;
      stream = samples.listen(
        mode != Mode.recorded
            ? session.add
            : (bytes) {
                if (recording16.length + bytes.length <= _maxBytes) {
                  recording16.add(bytes);
                }
              },
        onError: (Object _) => finish(discard: true),
      );
      timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => seconds = t.tick);
        if (t.tick >= 16) finish(); // The API accepts at most 16 seconds.
      });
      setState(() {
        seconds = 0;
        phase = Phase.recording;
      });
    } catch (e) {
      session.close();
      api = null;
      if (mounted) {
        setState(() {
          error = e is _Message
              ? e.text
              : 'Could not start the microphone. Check permission and retry.';
          phase = Phase.ready;
        });
      }
    }
  }

  Future<void> finish({bool discard = false}) async {
    if (!mounted || phase != Phase.recording) return;
    timer?.cancel();
    final session = api!;
    setState(() => phase = Phase.processing);
    StockResult? output;
    String? message;
    try {
      await recorder.stop().timeout(const Duration(seconds: 5));
      await stream?.cancel().timeout(const Duration(seconds: 2));
      if (discard) {
        session.close();
        message = 'Recording interrupted and discarded.';
      } else if (mode != Mode.recorded) {
        output = await session.finish();
      } else {
        final pcm = recording16.takeBytes();
        if (pcm.length < 3200) {
          message = 'Recording too short. Try again.';
        } else {
          output = await transcribeRecording(pcm);
        }
      }
    } on TimeoutException {
      message = 'Timed out. Try again.';
    } catch (_) {
      message = 'The API did not return a result. Try again.';
    } finally {
      session.close();
      api = null;
      stream = null;
      if (mounted) {
        setState(() {
          result = output;
          error = message;
          draft = '';
          phase = Phase.ready;
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) finish(discard: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    api?.close();
    stream?.cancel();
    recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recording = phase == Phase.recording;
    final busy = phase == Phase.starting || phase == Phase.processing;
    final r = result;
    return Scaffold(
      appBar: AppBar(title: const Text('Khmer stock code')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<Mode>(
                segments: const [
                  ButtonSegment(
                    value: Mode.live,
                    icon: Icon(Icons.graphic_eq),
                    label: Text('Live'),
                  ),
                  ButtonSegment(
                    value: Mode.code,
                    icon: Icon(Icons.pin),
                    label: Text('Code'),
                  ),
                  ButtonSegment(
                    value: Mode.recorded,
                    icon: Icon(Icons.upload),
                    label: Text('Record & send'),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: phase == Phase.ready
                    ? (value) => setState(() {
                        mode = value.first;
                        result = null;
                        error = null;
                      })
                    : null,
              ),
              const SizedBox(height: 12),
              Text(switch (phase) {
                Phase.recording => 'Listening · ${seconds}s',
                Phase.processing =>
                  mode != Mode.recorded ? 'Finishing…' : 'Sending to the API…',
                Phase.starting => 'Connecting…',
                _ =>
                  mode == Mode.code
                      ? 'Say the code one digit at a time.'
                      : 'Say a stock code or a number.',
              }),
              const SizedBox(height: 16),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          recording || busy
                              ? (draft.isEmpty ? 'Listening…' : draft)
                              : (r?.text.isNotEmpty ?? false)
                              ? r!.text
                              : 'Your words will appear here.',
                          style: theme.textTheme.displaySmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        if (r != null && r.candidates.length > 1) ...[
                          const SizedBox(height: 8),
                          const Text('Which code did you say?'),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final c in r.candidates)
                                ActionChip(
                                  label: Text(c),
                                  onPressed: () => setState(
                                    () => result = StockResult(
                                      r.transcript,
                                      c,
                                      const [],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (r != null && r.unclear.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text('Number unclear. Did you mean:'),
                          for (final u in r.unclear)
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final v in u.suggestions)
                                  ActionChip(
                                    label: Text(v),
                                    onPressed: () => setState(
                                      () => result = StockResult(
                                        r.transcript,
                                        r.text.replaceFirst(u.source, v),
                                        [
                                          for (final o in r.unclear)
                                            if (o != u) o,
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (error != null)
                SelectableText(
                  error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: switch (phase) {
                  Phase.ready => start,
                  Phase.recording => () => finish(),
                  _ => null,
                },
                icon: Icon(recording ? Icons.stop : Icons.mic),
                label: Text(switch (phase) {
                  Phase.ready => 'Start speaking',
                  Phase.starting => 'Starting…',
                  Phase.recording => 'Stop',
                  Phase.processing => 'Processing…',
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _maxBytes = 16 * 32000;

class _Message implements Exception {
  const _Message(this.text);
  final String text;
}
