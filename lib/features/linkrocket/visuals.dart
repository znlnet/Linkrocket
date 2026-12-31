part of 'dashboard.dart';

class _RocketTabs extends StatelessWidget {
  const _RocketTabs({required this.items, required this.selected, required this.onSelected, required this.wide});

  final List<({int value, String title, IconData icon})> items;
  final int selected;
  final ValueChanged<int> onSelected;
  final bool wide;

  @override
  Widget build(BuildContext c) => DecoratedBox(
    decoration: BoxDecoration(color: tint(c), borderRadius: BorderRadius.circular(14)),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, box) {
          // The desktop sidebar can be much narrower than the window, especially while resizing.
          final showIcons = wide && box.maxWidth / items.length >= 36 + MediaQuery.textScalerOf(c).scale(15) * 4;
          return Row(
            children: [
              for (final item in items)
                Expanded(
                  child: Semantics(
                    selected: selected == item.value,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: const Size(0, 40),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: shape(11),
                        foregroundColor: selected == item.value ? accent(c) : hint(c),
                        backgroundColor: selected == item.value ? paper(c) : Colors.transparent,
                      ),
                      onPressed: () => onSelected(item.value),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (showIcons) ...[Icon(item.icon, size: 18), const SizedBox(width: 7)],
                          Flexible(
                            child: Text(
                              item.title,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: showIcons ? 15 : 13, fontWeight: semi),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _Flag extends StatelessWidget {
  const _Flag(this.n, this.size);
  final RocketNode n;
  final double size;
  @override
  Widget build(BuildContext c) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: tint(c),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .08), blurRadius: 2)],
    ),
    child: n.country.isEmpty
        ? Icon(Icons.language_rounded, size: size * .7, color: accent(c))
        : Stack(
            alignment: Alignment.center,
            children: [
              Text(n.country.toUpperCase(), style: face(size * .34, semi, accent(c))),
              CircleFlag(n.country, size: size),
            ],
          ),
  );
}

class _Delay extends StatelessWidget {
  const _Delay(this.ms);
  final int ms;
  @override
  Widget build(BuildContext c) {
    final timeout = ms >= 65000;
    return Text(
      ms <= 0
          ? '—'
          : timeout
          ? '未连通'
          : '$ms ms',
      style: face(
        14,
        semi,
        ms <= 0
            ? hint(c)
            : timeout
            ? const Color(0xfff35467)
            : ok(c),
      ),
    );
  }
}

class _Elapsed extends StatelessWidget {
  const _Elapsed(this.start, this.wide);
  final DateTime? start;
  final bool wide;
  @override
  Widget build(BuildContext c) {
    Widget clock() {
      final elapsed = start == null ? Duration.zero : DateTime.now().difference(start!);
      String two(int v) => v.toString().padLeft(2, '0');
      return Text(
        [two(elapsed.inHours), two(elapsed.inMinutes % 60), two(elapsed.inSeconds % 60)].join(':'),
        style: face(
          wide ? 22 : 19,
          FontWeight.w500,
          hint(c),
        ).copyWith(fontFeatures: [const FontFeature.tabularFigures()]),
      );
    }

    if (start == null) return clock();
    return StreamBuilder<int>(
      stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
      builder: (_, _) => clock(),
    );
  }
}

class _Orb extends StatefulWidget {
  const _Orb({required this.size, required this.phase, required this.onTap, this.action});
  final String? action;
  final double size;
  final Phase phase;
  final VoidCallback onTap;
  @override
  State<_Orb> createState() => _OrbState();
}

class _OrbState extends State<_Orb> with SingleTickerProviderStateMixin {
  late final AnimationController a = AnimationController(vsync: this, duration: const Duration(seconds: 16));
  @override
  void dispose() {
    a.dispose();
    super.dispose();
  }

  bool pressed = false;
  bool get working => [Phase.starting, Phase.reloading, Phase.stopping].contains(widget.phase);
  bool get idle => widget.phase == Phase.idle || widget.phase == Phase.failed;
  void update() {
    if ((!working && widget.phase != Phase.connected) || MediaQuery.disableAnimationsOf(context)) {
      a.stop();
      a.value = 0;
      return;
    }
    a.repeat(period: working ? const Duration(milliseconds: 1200) : const Duration(seconds: 18));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    update();
  }

  @override
  void didUpdateWidget(_Orb old) {
    super.didUpdateWidget(old);
    if (old.phase != widget.phase) update();
  }

  @override
  Widget build(BuildContext c) {
    final dark = night(c);
    final s = widget.size;
    return RepaintBoundary(
      child: SizedBox(
        height: s,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: CustomPaint(painter: _Waves(dark))),
            IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 380),
                width: s,
                height: s,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: dark ? iris.withValues(alpha: .85) : Colors.white, width: 1.4),
                  gradient: RadialGradient(
                    colors: [
                      violet.withValues(alpha: .35),
                      iris.withValues(alpha: idle ? 0.05 : .14),
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      blurRadius: s * .19,
                      color: violet.withValues(alpha: idle ? 0.12 : .26),
                    ),
                  ],
                ),
              ),
            ),
            RotationTransition(
              turns: a,
              child: Transform.rotate(
                angle: math.pi * .26,
                child: SizedBox.square(
                  dimension: s,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Transform.translate(
                      offset: Offset(0, -s * .028),
                      child: Container(
                        width: s * .058,
                        height: s * .058,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: iris, blurRadius: 10, spreadRadius: 2)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 320),
              height: s * .8,
              width: s * .8,
              padding: EdgeInsets.all(s * .018),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dark ? const Color(0xffbaabff) : const Color(0xfff6f5ff),
                boxShadow: [
                  BoxShadow(
                    color: violet.withValues(alpha: idle ? 0.14 : .45),
                    blurRadius: s * .118,
                    offset: Offset(0, s * .025),
                  ),
                ],
              ),
              child: Material(
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                color: Colors.transparent,
                child: Ink(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: const Alignment(-.54, -1),
                      end: const Alignment(.4, 1),
                      colors: idle
                          ? [const Color(0xffb3a3ff), const Color(0xff7965f8), const Color(0xff5933eb)]
                          : [const Color(0xffc297ff), const Color(0xff7a46ff), const Color(0xff4e21f4)],
                      stops: const [0, .49, 1],
                    ),
                  ),
                  child: Semantics(
                    button: true,
                    label: widget.action ?? (idle ? '连接' : '断开连接'),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.onTap,
                      onHighlightChanged: (value) {
                        if (mounted && value != pressed) setState(() => pressed = value);
                      },
                      child: Center(
                        child: widget.phase == Phase.connected && !pressed
                            ? CustomPaint(
                                key: const ValueKey('rocket-flight'),
                                size: Size.square(s * .74),
                                painter: _Flight(a),
                              )
                            : CustomPaint(
                                key: const ValueKey('rocket-power'),
                                size: Size.square(s * .245),
                                painter: _Power(),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Power extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .098
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromLTWH(w * .065, w * .085, w * .87, w * .87), -math.pi * .29, math.pi * 1.58, false, p);
    canvas.drawLine(Offset(w / 2, -.045 * w), Offset(w / 2, .421 * w), p);
  }

  @override
  bool shouldRepaint(_Power old) => false;
}

class _Waves extends CustomPainter {
  const _Waves(this.dark);
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    for (int i = 0; i < 2; i++) {
      final path = Path()
        ..moveTo(0, h * (.53 + i * .23))
        ..cubicTo(w * .23, h * (.20 + i * .48), w * .55, h * (1.04 - i * .1), w * .79, h * (.50 + i * .1))
        ..cubicTo(w * .89, h * (.30 + i * .18), w * .97, h * (.28 + i * .18), w, h * (.22 + i * .16));
      final hue = i == 0 ? const Color(0xff537aff) : const Color(0xff846afa);
      final fill = Path.from(path)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              hue.withValues(alpha: dark ? 0.26 : .13),
              hue.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTWH(0, h * .3, w, h * .57)),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.05
          ..color = hue.withValues(alpha: dark ? 0.65 : .09),
      );
    }
  }

  @override
  bool shouldRepaint(_Waves old) => dark != old.dark;
}

class _Traffic extends StatelessWidget {
  const _Traffic(this.up, this.rate, this.series, this.wide);
  final bool up;
  final bool wide;
  final int rate;
  final List<int> series;
  @override
  Widget build(BuildContext c) {
    final color = up ? const Color(0xffae54ff) : const Color(0xff318bff);
    final pow = rate <= 0 ? 0 : (math.log(rate) / math.log(1024)).floor().clamp(0, 3);
    final value = rate / math.pow(1024, pow);
    final unit = ['B/s', 'KB/s', 'MB/s', 'GB/s'][pow];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, color: color, size: 19),
            const SizedBox(width: 3),
            Text(up ? '上传' : '下载', style: face(wide ? 15 : 13, semi, hint(c))),
          ],
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              text: value.toStringAsFixed(pow == 0 ? 0 : 1),
              style: face(wide ? 28 : 24, heavy, ink(c)),
              children: [TextSpan(text: ' $unit', style: face(wide ? 17 : 15, FontWeight.w500, hint(c)))],
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          height: wide ? 35 : 25,
          child: CustomPaint(painter: _Chart(series, color)),
        ),
      ],
    );
  }
}

class _Chart extends CustomPainter {
  _Chart(this.series, this.color);
  final List<int> series;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final top = series.fold<int>(1, math.max);
    final d = series.length <= 1 ? [0, ...series] : series;
    final dx = size.width / (d.length - 1);
    double y(int i) => size.height * (.89 - .76 * d[i] / top);
    final path = Path()..moveTo(0, y(0));
    for (int i = 1; i < d.length; i++) {
      final x = dx * (i - .5);
      path.cubicTo(x, y(i - 1), x, y(i), dx * i, y(i));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      path
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .25), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_Chart old) => series != old.series;
}

// Reuse the orbit clock so the two loops stop together under reduced motion.
class _Flight extends CustomPainter {
  _Flight(this.clock) : super(repaint: clock);
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final cycle = clock.value * 6;
    final phase = cycle * math.pi * 2;
    canvas.save();
    canvas.scale(size.width / 120);
    canvas.translate(60, 60);
    canvas.rotate(math.pi * .19);
    final brush = Paint()..strokeCap = StrokeCap.round;
    // Stagger the star trails and fade both ends before each wrap.
    for (var i = 0; i < 14; i++) {
      final x = (i.isEven ? -1 : 1) * (14.0 + (i * 17) % 33);
      final length = math.sqrt(53 * 53 - x * x);
      final t = (cycle * (1 + i % 3) + i * .618) % 1;
      final y = (t * 2 - 1) * length;
      brush
        ..color = Colors.white.withValues(alpha: math.sin(math.pi * t) * .52)
        ..strokeWidth = i % 4 == 0 ? 1.9 : 1.1;
      canvas.drawLine(Offset(x, y), Offset(x, y - 2 - i % 6), brush);
    }
    canvas.translate(math.sin(phase) * 1.1, -2 + math.cos(phase) * 3.2);
    final tail = 41 + 3 * math.sin(phase * 5) + 1.6 * math.sin(phase * 9);
    brush.shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xffffffff), Color(0xff8cf6ff), Color(0x008ad3ff)],
    ).createShader(Rect.fromLTRB(-8, 20, 8, tail));
    canvas.drawPath(
      Path()
        ..moveTo(-6, 20)
        ..quadraticBezierTo(-5, 32, 0, tail)
        ..quadraticBezierTo(5, 32, 6, 20)
        ..close(),
      brush,
    );
    brush.shader = null;
    brush.color = const Color(0xffded8ff);
    for (final sign in [-1.0, 1.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(11 * sign, 1)
          ..quadraticBezierTo(23 * sign, 8, 19 * sign, 24)
          ..lineTo(10 * sign, 16)
          ..close(),
        brush,
      );
    }
    brush.color = Colors.white;
    final hull = Path()
      ..moveTo(0, -32)
      ..cubicTo(11, -23, 14, -6, 8, 15)
      ..quadraticBezierTo(0, 18, -8, 15)
      ..cubicTo(-14, -6, -11, -23, 0, -32)
      ..close();
    canvas.drawPath(hull, brush);
    brush.color = const Color(0xff7543f6);
    canvas.drawCircle(const Offset(0, -9), 6, brush);
    brush.color = const Color(0xffb9f6ff);
    canvas.drawCircle(const Offset(-1.3, -10.6), 2.1, brush);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Flight old) => clock != old.clock;
}

class _PanelIcon extends CustomPainter {
  const _PanelIcon(this.color, this.expand);
  final Color color;
  final bool expand;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(1.5, 3, 21.5, 20), const Radius.circular(3.4)), p);
    canvas.drawLine(const Offset(15, 3.5), const Offset(15, 19.5), p);
    final d = expand ? -1.45 : 1.45;
    canvas.drawPath(
      Path()
        ..moveTo(8.2 - d, 8.5)
        ..lineTo(8.2 + d, 11.5)
        ..lineTo(8.2 - d, 14.5),
      p,
    );
  }

  @override
  bool shouldRepaint(_PanelIcon old) => color != old.color || expand != old.expand;
}
