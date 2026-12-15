// Match documented product prefixes and the Lansitec advertising UUID family.
// Generic FFF0/Apple manufacturer IDs alone are not vendor identification.
bool isLansitecAdvertisement(String name, Map<int, List<int>> manufacturer) {
  final n = name.trim().toLowerCase();
  if (n == 'ls' || n.startsWith('lansitec') || RegExp(r'^b0(?:02|03|05|06|10|14)(?:$|[_\s-])').hasMatch(n) || RegExp(r'^ls(?:[_\s-]|beacon|lte|lora|nb)').hasMatch(n)) return true;
  final bytes = manufacturer[0x004c];
  const prefix = [0xf2,0xa5,0x2d,0x43,0xe0,0xab,0x48,0x9c,0xb6,0x4c,0x4a,0x83,0x00,0x14,0x67];
  return bytes != null && bytes.length >= 23 && bytes[0] == 2 &&
    (bytes[1] == 0x15 || bytes[1] == 0x16) &&
    Iterable.generate(prefix.length).every((i) => bytes[i + 2] == prefix[i]);
}

String lastSeenLabel(DateTime timestamp, DateTime now) {
  final seconds = now.difference(timestamp).inSeconds;
  if (seconds < 3) return 'Seen just now';
  if (seconds < 60) return 'Seen ${seconds}s ago';
  return 'Seen ${seconds ~/ 60}m ago';
}
