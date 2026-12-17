part of 'main.dart';

extension _Pairing on _Shell {
  Widget pairing() {
    final l = h.link;
    final waiting = l != null && l.room.isEmpty;
    final addresses = h.nearby.ips;
    final ip = addresses.isEmpty
        ? ''
        : addresses[addressIndex % addresses.length];
    final room = l?.room ?? '';
    Widget code(String value) => Text(
      '${value.substring(0, 3)} ${value.substring(3)}',
      style: face(34, c.onSurface, FontWeight.w800).copyWith(letterSpacing: 4),
    );
    Widget qr(String value) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.outlineVariant),
      ),
      child: QrImageView(data: value, size: 180, gapless: true),
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 530),
        child: panel(
          Column(
            children: [
              if (waiting) ...[
                badge(I.shieldCheck, size: 58),
                gap,
                Text(l.status, style: face(22)),
                gap,
                if (l.sas.isEmpty)
                  const LinearProgressIndicator()
                else ...[
                  Text(l.peer, style: face(16)),
                  gap,
                  code(l.sas),
                  gap,
                  small(
                    'Confirm only if both devices show these same six digits.',
                  ),
                  gap,
                  if (!l.approved)
                    FilledButton.icon(
                      onPressed: l.approve,
                      icon: const Icon(I.check, size: 18),
                      label: const Text('Codes match'),
                    ),
                ],
                gap,
                TextButton(
                  onPressed: h.disconnect,
                  child: const Text('Cancel pairing'),
                ),
              ] else if (room.isNotEmpty) ...[
                Text('Pair over the internet', style: face(20)),
                gap,
                qr('flylink://join?code=$room'),
                gap,
                code(room),
                gap,
                small(
                  'Scan or enter this code on the other device within 5 minutes.',
                ),
                TextButton(
                  onPressed: h.disconnect,
                  child: const Text('Cancel'),
                ),
              ] else ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Nearby'),
                      icon: Icon(I.wifi),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Internet'),
                      icon: Icon(I.globe),
                    ),
                  ],
                  selected: {h.online},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) {
                    h.online = s.first;
                    h.changed();
                  },
                ),
                const SizedBox(height: 24),
                if (h.online) ...[
                  Text('Different networks', style: face(20)),
                  gap,
                  small(
                    'Use the same pairing service on both devices. Internet mode supports text and files.',
                  ),
                  gap,
                  if (h.service.isEmpty)
                    OutlinedButton(
                      onPressed: () => h.go(4),
                      child: const Text('Configure pairing service'),
                    )
                  else ...[
                    TextField(
                      key: const ValueKey('code'),
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        hintText: 'Enter six digits',
                      ),
                      onChanged: (s) {
                        if (s.length == 6) h.connect(code: s);
                      },
                    ),
                    FilledButton.icon(
                      onPressed: h.connecting ? null : () => h.connect(),
                      icon: const Icon(I.qrCode),
                      label: const Text('Create new code'),
                    ),
                  ],
                ] else if (h.computer) ...[
                  Text('Scan with your phone', style: face(21)),
                  gap,
                  if (ip.isNotEmpty && h.nearby.port != 0) ...[
                    qr('flylink://lan?ip=$ip&port=${h.nearby.port}'),
                    gap,
                    small(
                      'On your phone, open Flylink → Pair device → Scan QR code.',
                    ),
                    gap,
                    if (addresses.length > 1)
                      DropdownButton<String>(
                        value: ip,
                        items: [
                          for (final s in addresses)
                            DropdownMenuItem(value: s, child: Text(s)),
                        ],
                        onChanged: (s) =>
                            repaint(() => addressIndex = addresses.indexOf(s!)),
                      ),
                    SelectableText(
                      '$ip:${h.nearby.port}',
                      style: face(13, mute),
                    ),
                  ] else
                    small('Connect to a private Wi-Fi or Ethernet network.'),
                  TextButton.icon(
                    onPressed: h.retryDiscovery,
                    icon: const Icon(I.refreshCw, size: 15),
                    label: const Text('Refresh network'),
                  ),
                ] else ...[
                  heading(
                    'Nearby computers',
                    end: IconButton(
                      tooltip: 'Refresh',
                      onPressed: h.retryDiscovery,
                      icon: const Icon(I.refreshCw, size: 18),
                    ),
                  ),
                  if (h.nearby.devices.isEmpty) ...[
                    gap,
                    small(
                      'Open Flylink on a PC connected to the same network.',
                    ),
                    gap,
                  ],
                  for (final d in h.nearby.devices)
                    ListTile(
                      leading: badge(I.monitor),
                      title: Text(d.name ?? 'Computer'),
                      trailing: const Icon(I.chevronRight),
                      onTap: () => h.connect(
                        address: d.addresses!
                            .firstWhere((a) => privateIp(a.address))
                            .address,
                        port: d.port,
                      ),
                    ),
                  gap,
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'PC address and port',
                      helperText: 'Example  192.168.1.2:49152',
                    ),
                    onSubmitted: (value) {
                      final parts = value.trim().split(':');
                      h.connect(
                        address: parts.first,
                        port: int.tryParse(parts.last),
                      );
                    },
                  ),
                ],
                if (!h.computer) ...[
                  gap,
                  OutlinedButton.icon(
                    onPressed: () async {
                      final result = await Navigator.of(context).push<String>(
                        MaterialPageRoute(builder: (_) => const Scanner()),
                      );
                      if (result != null) h.scan(result);
                    },
                    icon: const Icon(I.scanLine),
                    label: const Text('Scan QR code'),
                  ),
                ],
                if (h.connecting) ...[gap, const LinearProgressIndicator()],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class Scanner extends StatefulWidget {
  const Scanner({super.key});
  @override
  State<Scanner> createState() => _Scanner();
}

class _Scanner extends State<Scanner> {
  bool read = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan Flylink code')),
    body: MobileScanner(
      onDetect: (capture) {
        final s = capture.barcodes.firstOrNull?.rawValue;
        if (!read && s != null) {
          read = true;
          Navigator.pop(context, s);
        }
      },
    ),
  );
}
