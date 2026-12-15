import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';

class PrivacyLink extends StatelessWidget {
  const PrivacyLink({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.privacy_tip_outlined),
    label: const Text('View or download privacy policy'),
    onPressed: () async {
      final policy = await rootBundle.loadString('assets/privacy.txt');
      if (!context.mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('Privacy policy')),
        body: SafeArea(child: Column(children: [
          Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: SelectableText(policy))),
          FilledButton.icon(icon: const Icon(Icons.download), label: const Text('Save a copy'), onPressed: () async {
            try {
              final saved = await const MethodChannel('lansitec/privacy').invokeMethod<bool>('save');
              if (ctx.mounted && saved == true) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Privacy policy saved.')));
            } catch (_) {
              if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Could not save the file. Choose another location.')));
            }
          }),
        ])),
      )));
    },
  );
}

class PrivacyWelcome extends StatefulWidget {
  const PrivacyWelcome({super.key, required this.child});
  final Widget child;
  @override
  State<PrivacyWelcome> createState() => _PrivacyWelcomeState();
}

class _PrivacyWelcomeState extends State<PrivacyWelcome> {
  bool? show;
  Box<dynamic>? box;
  @override
  void initState() {
    super.initState();
    load();
  }
  Future<void> load() async {
    var first = true;
    try {
      box = await Hive.openBox<dynamic>('app_notice');
      first = box?.get('privacy_17') != true;
    } catch (_) {}
    if (mounted) setState(() => show = first);
  }
  @override
  Widget build(BuildContext context) {
    if (show == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (!show!) return widget.child;
    return Scaffold(body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Lansitec config-debug app',style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 20),
        const Text('Bluetooth access lets you find and configure nearby devices. Android may also ask for location access to scan for beacons.'),
        const SizedBox(height: 12),
        const Text('Settings and logs are processed locally. Sharing a diagnostic report by email is optional. You can revisit this policy in Support.'),
        const PrivacyLink(),
        FilledButton(onPressed: () async {
          try { await box?.put('privacy_17', true); } catch (_) {}
          if (mounted) setState(() => show = false);
        }, child: const Text('Continue')),
      ]),
    ))));
  }
}
