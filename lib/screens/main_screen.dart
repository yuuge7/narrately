import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'library_screen.dart';

/// The app's root. The library is home; progress, settings and the player
/// open on top of it.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  @override
  void initState() {
    super.initState();
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    await Permission.notification.request();
  }

  @override
  Widget build(BuildContext context) => const LibraryScreen();
}
