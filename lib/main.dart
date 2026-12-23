import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'offline.dart';

void main() => runApp(const MainApp());

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'VTS ASR',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xff00685e)),
    home: Platform.isAndroid
        ? const OfflinePage()
        : const Scaffold(
            body: Center(
              child: Text(
                'Offline transcription is currently available on Android only.',
              ),
            ),
          ),
  );
}
