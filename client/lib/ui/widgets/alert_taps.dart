import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:miuchio/data/native/alert_phone.dart';

// Calls onTap once for each tapped alert, at launch or on the way back
class AlertTaps extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;

  const AlertTaps({super.key, required this.onTap, required this.child});

  @override
  State<AlertTaps> createState() => _AlertTapsState();
}

class _AlertTapsState extends State<AlertTaps> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_take());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_take());
  }

  Future<void> _take() async {
    if (await NativeAlertPhone.takeTap() && mounted) widget.onTap();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
