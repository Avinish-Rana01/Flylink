part of 'main.dart';

extension _Dashboard on _Shell {
  Widget home() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      connectionCard(),
      const SizedBox(height: 22),
      LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 660
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: dropPanel()),
                  const SizedBox(width: 20),
                  Expanded(child: notePanel()),
                ],
              )
            : Column(children: [dropPanel(), gap, notePanel()]),
      ),
      const SizedBox(height: 22),
      historyPanel(true),
    ],
  );
  Widget connectionCard() => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      gradient: const LinearGradient(
        colors: [Color(0xff101d43), Color(0xff193a92), Color(0xff315cf4)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: LayoutBuilder(
      builder: (context, b) {
        final compact = b.maxWidth < 545;
        final ready = h.ready;
        final label = ready
            ? h.route
            : h.nearby.devices.isEmpty
            ? 'Ready to pair'
            : 'Device nearby';
        return Stack(
          alignment: Alignment.centerRight,
          children: [
            Positioned.fill(child: CustomPaint(painter: _Orbit(compact))),
            if (b.maxWidth >= 300)
              Positioned(
                right: compact ? 8 : 36,
                top: compact ? 29 : 18,
                child: SizedBox(
                  width: compact ? 95 : 218,
                  height: compact ? 90 : 162,
                  child: const CustomPaint(painter: _Devices()),
                ),
              ),
            Padding(
              padding: EdgeInsets.all(compact ? 20 : 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(ready ? I.wifi : I.radar, size: 16, color: mint),
                      const SizedBox(width: 8),
                      Text(label, style: face(13, const Color(0xffc9e6ff))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: EdgeInsets.only(right: compact ? 90 : 235),
                    child: Text(
                      ready
                          ? h.peer
                          : (h.computer
                                ? 'Connect your phone'
                                : 'Connect your PC'),
                      style: face(
                        compact ? 23 : 30,
                        Colors.white,
                        FontWeight.w700,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Padding(
                    padding: EdgeInsets.only(right: compact ? 95 : 235),
                    child: Text(
                      ready
                          ? 'Encrypted connection • Ready to share'
                          : h.computer
                          ? 'Scan a QR code or pair over Wi-Fi.'
                          : 'Find your computer or scan its QR code.',
                      style: face(14, const Color(0xffc5d7ff), FontWeight.w400),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xff153676),
                        ),
                        onPressed: ready ? () => h.go(1) : h.pair,
                        icon: Icon(ready ? I.send : I.qrCode, size: 17),
                        label: Text(
                          ready
                              ? 'Send files'
                              : h.computer
                              ? 'Show QR code'
                              : 'Pair device',
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(40, 44),
                        ),
                        onPressed: () => h.go(2),
                        icon: const Icon(I.radio, size: 17),
                        label: const Text('Stream'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
  Widget dropPanel() => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading('Send files', end: Icon(I.folderOpen, size: 20, color: mute)),
        gap,
        DropTarget(
          onDragEntered: (_) => repaint(() => hovering = true),
          onDragExited: (_) => repaint(() => hovering = false),
          onDragDone: (e) {
            repaint(() => hovering = false);
            h.stage(e.files.map((x) => x.path).toList());
          },
          child: Material(
            color: c.primary.withValues(alpha: hovering ? .13 : .04),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: h.pick,
              child: CustomPaint(
                painter: _Dashes(c.primary.withValues(alpha: .42)),
                child: Container(
                  alignment: Alignment.center,
                  width: double.infinity,
                  constraints: BoxConstraints(minHeight: wide ? 176 : 132),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      badge(I.upload, size: 42),
                      const SizedBox(height: 10),
                      Text(
                        hovering
                            ? 'Release to add files'
                            : h.computer
                            ? 'Drop files here'
                            : 'Choose files',
                        style: face(15),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        h.computer
                            ? 'or browse your computer'
                            : 'Photos, videos and documents',
                        textAlign: TextAlign.center,
                        style: face(13, c.primary, FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
  Widget notePanel() => panel(
    Column(
      children: [
        heading(
          'Quick text',
          end: Icon(I.textCursorInput, size: 20, color: mute),
        ),
        gap,
        SizedBox(
          height: 116,
          child: TextField(
            controller: h.editor,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            decoration: const InputDecoration(
              hintText: 'Type or paste a note, link or code…',
              contentPadding: EdgeInsets.all(14),
            ),
          ),
        ),
        gap,
        Row(
          children: [
            TextButton.icon(
              onPressed: () async {
                final value = await Clipboard.getData('text/plain');
                if (value?.text != null) h.editor.text = value!.text!;
              },
              icon: const Icon(I.clipboard, size: 16),
              label: const Text('Paste'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: h.sendNote,
              icon: const Icon(I.send, size: 16),
              label: const Text('Send'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Orbit extends CustomPainter {
  const _Orbit(this.compact);
  final bool compact;
  @override
  void paint(Canvas canvas, Size size) {
    final focus = Offset(size.width - (compact ? 52 : 135), size.height * .51);
    for (var i = 0; i < 22; i++) {
      canvas.drawCircle(
        focus,
        52 + i * 13,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: .15 - i * .006),
      );
    }
    for (final point in [
      const Offset(-.17, .19),
      const Offset(-.06, .79),
      const Offset(-.41, .68),
      const Offset(-.3, .25),
    ]) {
      final o = Offset(
        size.width + point.dx * size.width,
        size.height * point.dy,
      );
      canvas.drawCircle(o, 3, Paint()..color = mint);
    }
  }

  @override
  bool shouldRepaint(_Orbit old) => compact != old.compact;
}

class _Devices extends CustomPainter {
  const _Devices();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 218, size.height / 162);
    void rect(double x, double y, double w, double h, double r, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
        Paint()..color = color,
      );
    }

    const glass = Color(0xff102969), ice = Color(0xffc6e6ff);
    canvas.save();
    canvas.translate(2, 35);
    canvas.rotate(-.10);
    rect(8, 2, 150, 92, 10, ice);
    rect(12, 6, 142, 84, 7, glass);
    rect(0, 95, 168, 7, 4, Colors.white);
    rect(64, 95, 40, 3, 2, ice);
    rect(32, 25, 38, 38, 10, blue);
    rect(41, 34, 12, 5, 1, mint);
    rect(40, 38, 22, 13, 2, Colors.white);
    for (int i = 0; i < 3; i++) {
      rect(80, 30 + i * 10, 48 - i * 7, 4, 2, i == 0 ? mint : ice);
    }
    rect(32, 72, 91, 4, 3, blue);
    rect(32, 72, 65, 4, 3, mint);
    canvas.restore();
    canvas.save();
    canvas.translate(142, 31);
    canvas.rotate(.14);
    rect(0, 0, 65, 118, 13, Colors.white);
    rect(4, 4, 57, 110, 10, glass);
    rect(22, 8, 20, 4, 2, ice);
    rect(21, 105, 23, 3, 2, ice);
    for (int i = 0; i < 7; i++) {
      final y = [9, 16, 28, 43, 24, 14, 8][i].toDouble();
      rect(13 + i * 6, 59 - y / 2, 3.5, y, 2, mint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Devices old) => false;
}

class _Dashes extends CustomPainter {
  _Dashes(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final line = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)),
      );
    for (final segment in line.computeMetrics()) {
      for (double i = 0; i < segment.length; i += 9) {
        canvas.drawPath(
          segment.extractPath(i, i + 5),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = color,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => color != old.color;
}
