part of 'main.dart';

extension _Pages on _Shell {
  Widget transfers() => Column(
    children: [
      if (!h.ready) ...[connectionCard(), gap],
      if (h.staged.isNotEmpty) ...[
        panel(
          Column(
            children: [
              heading(
                'Ready to send',
                end: IconButton(
                  tooltip: 'Clear selection',
                  onPressed: () {
                    h.staged.clear();
                    h.changed();
                  },
                  icon: const Icon(I.x),
                ),
              ),
              for (final file in h.staged.take(6))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: badge(I.file),
                  title: Text(
                    path.basename(file),
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    onPressed: () {
                      h.staged.remove(file);
                      h.changed();
                    },
                    icon: const Icon(I.minus),
                  ),
                ),
              if (h.staged.length > 6)
                small('+ ${h.staged.length - 6} more files'),
              gap,
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: h.pick,
                    child: const Text('Add more'),
                  ),
                  FilledButton(
                    onPressed: h.sendFiles,
                    child: Text(
                      h.ready
                          ? 'Send ${h.staged.length} to ${h.peer}'
                          : 'Pair to send',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        gap,
      ],
      if (h.all.isNotEmpty) ...[
        panel(
          Column(
            children: [
              heading('Session activity'),
              for (final j in h.all.reversed.take(50)) job(j),
            ],
          ),
        ),
        gap,
      ],
      if (h.staged.isEmpty) ...[dropPanel(), gap],
      notePanel(),
    ],
  );
  Widget job(Job j) {
    final q = h.queue;
    final speed = j.speed;
    final live = ['Sending', 'Receiving'].contains(j.state) && !j.note;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              badge(
                j.note
                    ? I.messageSquareText
                    : j.out
                    ? I.arrowUpRight
                    : I.arrowDownLeft,
              ),
              space,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      j.name,
                      style: face(14),
                      overflow: TextOverflow.ellipsis,
                      maxLines: j.note ? 3 : 1,
                    ),
                    small(
                      '${j.out ? 'Sent' : 'Received'}  ·  ${bytes(j.size)}  ·  ${j.paused && !j.done ? 'Paused' : j.state}',
                    ),
                  ],
                ),
              ),
              if (j.note)
                IconButton(
                  tooltip: 'Copy text',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: j.name));
                    h.info('Copied');
                  },
                  icon: const Icon(I.copy, size: 18),
                ),
              if (live)
                IconButton(
                  tooltip: j.paused ? 'Resume' : 'Pause',
                  onPressed: () => q?.pause(j),
                  icon: Icon(j.paused ? I.play : I.pause, size: 18),
                ),
              if (!j.done && !j.note && j.state != 'Verifying')
                IconButton(
                  tooltip: 'Cancel',
                  onPressed: () => q?.cancel(j),
                  icon: const Icon(I.x, size: 18),
                ),
              if (j.done && j.state != 'Complete' && j.out && !j.note)
                IconButton(
                  tooltip: 'Retry',
                  onPressed: () => h.stage([j.path]),
                  icon: const Icon(I.rotateCw),
                ),
              if (!j.note && !j.out && j.state == 'Complete')
                IconButton(
                  tooltip: 'Open file',
                  onPressed: () => open(j.path),
                  icon: const Icon(I.externalLink, size: 18),
                ),
            ],
          ),
          if (j.state == 'Incoming') ...[
            gap,
            Text('Accept this file from ${h.peer}?'),
            gap,
            FilledButton(
              onPressed: () => q?.accept(j),
              child: const Text('Accept file'),
            ),
          ],
          if (live) ...[
            gap,
            LinearProgressIndicator(
              value: j.size == 0 ? 0 : j.position / j.size,
            ),
            small(
              '${bytes(j.position)}  ·  ${bytes(speed.round())}/s  ${speed == 0 ? '' : '·  ${((j.size - j.position) / speed).ceil()}s left'}',
            ),
          ],
        ],
      ),
    );
  }

  Future<void> open(String f) async {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['/select,', pWin(f)]);
      return;
    }
    final result = await OpenFilex.open(f);
    if (result.type != ResultType.done) h.info(result.message);
  }

  String pWin(String value) => value.replaceAll('/', '\\');
  Widget activity() => historyPanel(false);
  Widget historyPanel(bool preview) {
    final rows = h.history.take(preview ? 3 : 100);
    return panel(
      Column(
        children: [
          heading(
            preview ? 'Recent activity' : 'Transfers',
            end: preview
                ? TextButton(
                    onPressed: () => h.go(3),
                    child: const Text('View all'),
                  )
                : TextButton(
                    onPressed: h.history.isEmpty ? null : h.clear,
                    child: const Text('Clear history'),
                  ),
          ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Row(
                children: [
                  badge(I.inbox, color: mute),
                  space,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('No transfers yet', style: face(14)),
                        small('Files and notes you share will appear here.'),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
            for (final r in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: badge(
                  r['sending'] == 1 ? I.arrowUpRight : I.arrowDownLeft,
                ),
                title: Text(
                  r['title'],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: face(14),
                ),
                subtitle: small(
                  "${r['sending'] == 1 ? 'To' : 'From'} ${r['peer']}  ·  ${bytes(r['bytes'])}  ·  ${DateTime.fromMillisecondsSinceEpoch(r['stamp']).toString().substring(0, 16)}",
                ),
                onTap: r['path'] == '' ? null : () => open(r['path']),
                trailing: const Icon(
                  I.circleCheck,
                  size: 19,
                  color: Color(0xff12946d),
                ),
              ),
        ],
      ),
    );
  }

  Widget settings() => Column(
    children: [
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('This device'),
            gap,
            Text(h.name, style: face(20)),
            gap,
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Dark theme'),
              value: dark,
              onChanged: h.toggle,
            ),
            if (h.ready)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(h.peer),
                trailing: TextButton(
                  onPressed: h.disconnect,
                  child: const Text('Disconnect'),
                ),
              ),
            for (final entry in h.remembered.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(I.shieldCheck),
                title: Text(entry.value),
                subtitle: small('Trusted device'),
                trailing: TextButton(
                  onPressed: () => h.forget(entry.key),
                  child: const Text('Forget'),
                ),
              ),
            if (h.db != null) ...[
              gap,
              small(
                h.computer ? 'Received files' : 'Received files are stored inside the app. Use History to open them.',
              ),
              if (h.computer) SelectableText(h.root.path),
            ],
          ],
        ),
      ),
      gap,
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('Internet pairing'),
            gap,
            small(
              'Enter the same secure Flylink server on both devices. Nearby sharing works without a server.',
            ),
            gap,
            TextFormField(
              key: ValueKey(h.service),
              initialValue: h.service,
              keyboardType: TextInputType.url,
              onFieldSubmitted: h.saveServer,
              decoration: const InputDecoration(
                hintText: 'wss://your-server.example/pair',
              ),
              onChanged: (s) => _server = s,
            ),
            gap,
            FilledButton(
              onPressed: () => h.saveServer(_server ?? h.service),
              child: const Text('Save service'),
            ),
          ],
        ),
      ),
      gap,
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('Privacy'),
            gap,
            small(
              'Compare the pairing numbers on both devices. File transfers require approval. History keeps file details but excludes text content.',
            ),
            gap,
            OutlinedButton(
              onPressed: h.clear,
              child: const Text('Clear history'),
            ),
          ],
        ),
      ),
    ],
  );
  Widget streamPage() {
    final m = h.media;
    final busy = m.active || m.starting;
    final local = h.ready && !h.link!.remote;
    return Column(
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                busy
                    ? m.wired
                          ? 'USB stream'
                          : 'Live stream'
                    : 'Stream to Windows',
                end: badge(I.radio),
              ),
              gap,
              small(
                busy
                    ? m.wired
                          ? 'Check the scrcpy window or OBS mixer.'
                          : '${h.peer}  ·  Local Wi-Fi'
                    : h.computer
                    ? 'Start local sharing on your phone, or connect a USB cable for advanced mode.'
                    : 'Pick what you want to share with your PC.',
              ),
              gap,
              if (!busy) ...[
                for (final opt in [
                  (
                    'audio',
                    I.audioLines,
                    'Audio only',
                    'Game sound with video turned off',
                  ),
                  (
                    'both',
                    I.monitorPlay,
                    'Screen + audio',
                    'Picture and device sound',
                  ),
                  ('video', I.monitor, 'Screen only', 'Video without audio'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: m.mode == opt.$1
                          ? c.primary.withValues(alpha: .09)
                          : c.onSurface.withValues(alpha: .03),
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        shape: rounded(12),
                        title: Text(opt.$3, style: face(15)),
                        subtitle: small(opt.$4),
                        leading: Icon(opt.$2, color: c.primary),
                        onTap: () {
                          m.mode = opt.$1;
                          h.changed();
                        },
                        trailing: Icon(
                          m.mode == opt.$1 ? I.circleCheck : I.circle,
                          color: m.mode == opt.$1 ? c.primary : mute,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                gap,
                Wrap(
                  spacing: 24,
                  runSpacing: 10,
                  children: [
                    if (m.mode != 'video')
                      option('Audio buffer', m.buffer, {
                        10: 'Low latency · 10 ms',
                        20: 'Balanced · 20 ms',
                        60: 'Stable · 60 ms',
                      }, (n) => m.buffer = n),
                    if (m.mode != 'audio') ...[
                      option('Resolution', m.resolution, {
                        720: '720p',
                        1080: '1080p',
                      }, (n) => m.resolution = n),
                      option('Frame rate', m.fps, {
                        30: '30 fps',
                        60: '60 fps',
                      }, (n) => m.fps = n),
                    ],
                  ],
                ),
                gap,
                if (h.computer)
                  FilledButton.icon(
                    onPressed: () => m.start(usb: true),
                    icon: const Icon(I.usb, size: 18),
                    label: const Text('Start via USB'),
                  )
                else if (local)
                  FilledButton.icon(
                    onPressed: m.start,
                    icon: const Icon(I.play, size: 18),
                    label: const Text('Start sharing'),
                  )
                else if (!h.ready)
                  FilledButton(
                    onPressed: h.pair,
                    child: const Text('Pair over Wi-Fi'),
                  )
                else
                  small('Disconnect and pair over local Wi-Fi to stream.'),
              ] else ...[
                Text(
                  m.starting ? 'Waiting for permission…' : m.elapsed,
                  style: face(32),
                ),
                if (!m.wired && m.mode != 'video') ...[
                  gap,
                  LinearProgressIndicator(
                    value: m.peak,
                    minHeight: 10,
                    color: mint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  gap,
                  small(
                    m.peak > .001
                        ? 'Audio detected'
                        : 'Play a sound to test. Some apps block capture.',
                  ),
                ],
                if (!m.wired && m.mode != 'audio')
                  small('${m.rate} video packets/s'),
                gap,
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.error,
                    foregroundColor: c.onError,
                  ),
                  onPressed: m.stop,
                  icon: const Icon(I.square, size: 16),
                  label: const Text('Stop sharing'),
                ),
              ],
            ],
          ),
        ),
        gap,
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(h.computer ? 'OBS Studio setup' : 'Before you start'),
              gap,
              if (h.computer) ...[
                small(
                  '1. For USB, install scrcpy on PATH. Enable USB debugging and authorize this PC on the phone. Connect one phone at a time.',
                ),
                gap,
                small(
                  '2. Add Application Audio Capture in OBS. Select Flylink for Wi-Fi or scrcpy for USB. Disable duplicate Desktop Audio.',
                ),
                gap,
                small(
                  '3. For video, use Window Capture on the mirror window. Wi-Fi video requires ffplay on PATH. Check the mixer before going live.',
                ),
              ] else
                small(
                  'Android will request capture permission. Audio Only sends eligible playback sound without capturing video or the microphone. Start your game and check the audio meter on your PC.',
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget option(
    String label,
    int n,
    Map<int, String> options,
    ValueChanged<int> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      small(label),
      DropdownButton<int>(
        value: n,
        items: [
          for (final e in options.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(e.value, style: face(14)),
            ),
        ],
        onChanged: (v) {
          change(v!);
          h.changed();
        },
      ),
    ],
  );
}
