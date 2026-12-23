import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// Host as seen from the phone. `adb reverse tcp:3210 tcp:3210` maps it to
/// the Mac. Override with `--dart-define=ASR_URL=ws://host:port/v1/live`.
const asrUrl = String.fromEnvironment(
  'ASR_URL',
  defaultValue: 'ws://127.0.0.1:3210/v1/live',
);

/// A number the API could not convert with certainty, and its possible
/// readings. Never use one without the user's confirmation.P
class UnclearNumber {
  UnclearNumber(this.source, this.suggestions);

  final String source;
  final List<String> suggestions;
}

class StockResult {
  StockResult(
    this.transcript,
    this.text,
    this.unclear, [
    this.candidates = const [],
  ]);

  final String transcript;

  /// The transcript with spoken numbers already converted to digits.
  final String text;
  final List<UnclearNumber> unclear;

  /// Digits-only mode: possible codes when the spoken digits are ambiguous
  /// (ប្រាំមួយ is 6 or 51). Empty otherwise. Always confirm with the user.
  final List<String> candidates;

  factory StockResult.fromJson(Map<String, dynamic> json) => StockResult(
    json['transcript'] as String? ?? '',
    json['text'] as String? ?? json['transcript'] as String? ?? '',
    [
      for (final n in json['numbers'] as List? ?? const [])
        if ((n as Map)['status'] != 'converted' &&
            (n['suggestions'] as List? ?? const []).isNotEmpty)
          UnclearNumber(n['source'] as String? ?? '', [
            for (final v in n['suggestions'] as List) v as String,
          ]),
    ],
    [
      if (json['status'] == 'ambiguous')
        for (final c in json['candidates'] as List? ?? const []) c as String,
    ],
  );
}

/// One spoken stock code per connection: stream 16 kHz mono PCM16, call
/// [finish], and receive the final result. [onPartial] replaces the draft.
class LiveApi {
  LiveApi(this.onPartial, this.onClosed, {this.path = '/v1/live'});

  /// `/v1/live` for text, `/v1/code/live` for digits only.
  final String path;

  final void Function(String text) onPartial;
  final void Function() onClosed;
  final _final = Completer<StockResult>();
  WebSocket? _socket;
  int? _carry;
  bool _stopped = false;

  Future<void> connect() async {
    final url = Uri.parse(asrUrl).replace(path: path).toString();
    final socket = await WebSocket.connect(url)
        .timeout(const Duration(seconds: 5));
    _socket = socket;
    if (kDebugMode) debugPrint('ASR connected: $url');
    socket.listen(
      (message) {
        if (message is! String) return;
        final json = jsonDecode(message) as Map<String, dynamic>;
        if (kDebugMode) debugPrint('ASR ${json['type']}: $message');
        if (json['type'] == 'final') {
          if (!_final.isCompleted) _final.complete(StockResult.fromJson(json));
        } else if (json['type'] == 'partial') {
          onPartial(
            json['text'] as String? ?? json['transcript'] as String? ?? '',
          );
        }
      },
      onError: (Object _) => _end(),
      onDone: _end,
      cancelOnError: true,
    );
  }

  void _end() {
    if (kDebugMode) debugPrint('ASR connection closed');
    if (!_final.isCompleted) {
      _final.completeError(const SocketException('Connection closed'));
      onClosed();
    }
  }

  /// The server requires an even byte count per message.
  void add(Uint8List bytes) {
    final socket = _socket;
    if (socket == null || _stopped || bytes.isEmpty) return;
    final builder = BytesBuilder(copy: false);
    if (_carry != null) builder.addByte(_carry!);
    builder.add(bytes);
    var data = builder.takeBytes();
    _carry = data.length.isOdd ? data.last : null;
    if (data.length.isOdd) {
      data = Uint8List.sublistView(data, 0, data.length - 1);
    }
    if (data.isNotEmpty) socket.add(data);
  }

  Future<StockResult> finish() async {
    _stopped = true;
    if (kDebugMode) debugPrint('ASR stop sent');
    _socket?.add('stop');
    try {
      return await _final.future.timeout(const Duration(seconds: 30));
    } finally {
      close();
    }
  }

  void close() {
    _stopped = true;
    _socket?.close();
    _socket = null;
    if (!_final.isCompleted) _final.future.ignore();
  }
}

/// Non-live mode: send one finished recording (raw 16 kHz mono PCM16, up to
/// 16 seconds) to POST /v1/transcribe and wait for the result.
Future<StockResult> transcribeRecording(Uint8List pcm) async {
  final live = Uri.parse(asrUrl);
  final url = live.replace(
    scheme: live.scheme == 'wss' ? 'https' : 'http',
    path: '/v1/transcribe',
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.postUrl(url);
    request.headers.contentType = ContentType.binary;
    request.add(pcm);
    final response = await request.close().timeout(const Duration(seconds: 30));
    final body = await utf8.decodeStream(response);
    if (kDebugMode) debugPrint('ASR transcribe ${response.statusCode}: $body');
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    return StockResult.fromJson(jsonDecode(body) as Map<String, dynamic>);
  } finally {
    client.close(force: true);
  }
}
