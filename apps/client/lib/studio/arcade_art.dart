import 'dart:math' as math;
import 'package:flutter/material.dart';

const mint = Color(0xff70e4ff);
const lilac = Color(0xffc0a0ff);
const sun = Color(0xffffd170);

class ArcadeSky extends StatefulWidget {
  const ArcadeSky({super.key});
  @override
  State<ArcadeSky> createState() => _ArcadeSkyState();
}

class _ArcadeSkyState extends State<ArcadeSky>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      clock.stop();
    } else if (!clock.isAnimating) {
      clock.repeat();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _Sky(clock), child: const SizedBox.expand()),
  );
}

class _Sky extends CustomPainter {
  _Sky(this.clock) : super(repaint: clock);
  final Animation<double> clock;
  static const sprite = [
    '          gg          ',
    '         gwwg         ',
    '          gg          ',
    '          dd          ',
    '     dddddddddddd     ',
    '    dwwwwwwwwwwwwd    ',
    '   dwwggggggggggggd   ',
    '  ddwgddddddddddggdd  ',
    ' dpdwdbbbbbbbbbbdgdppd',
    ' dpdwdbbggbbbbggdgdppd',
    ' dpdwdbbggbbbbggdgdppd',
    ' dpdgdbyybbbbbyydgdppd',
    '  ddgdbbbbggbbbbdadd  ',
    '   dgaddddddddddaad   ',
    '    daaaaaaaaaaaad    ',
    '     dddddddddddd     ',
    '  ddd   dggggd   ddd  ',
    ' dwggd dwwggggd dggwd ',
    ' dggad dwgppggd daggd ',
    '  ddd  dggaaaad  ddd  ',
    '        dddddd        ',
  ];
  @override
  void paint(Canvas c, Size s) {
    final brush = Paint();
    void rect(double x, double y, double w, double h, Color color) {
      c.drawRect(Rect.fromLTWH(x, y, w, h), brush..color = color);
    }

    final phase = clock.value * math.pi * 2;
    final w = s.width, h = s.height;
    final center = w * .68;
    final r = math.Random(81);
    for (int i = 0; i < 68; i++) {
      final x = r.nextDouble() * w, y = r.nextDouble() * h * .78;
      final color = (i.isEven ? mint : lilac).withValues(
        alpha: .6 + .35 * math.sin(phase + i),
      );
      rect(x, y, 2, 2, color);
      if (i % 7 == 0) {
        rect(x - 3, y, 8, 2, color);
        rect(x, y - 3, 2, 8, color);
      }
    }
    final u = math.min(w / 106, h / 63);
    c.save();
    c.translate(center, h * .44);
    c.scale(u);
    for (int y = -21; y <= 21; y++) {
      if (y > 8 && y % 3 == 0) continue;
      final x = math.sqrt(441 - y * y).roundToDouble();
      rect(
        -x,
        y.toDouble(),
        x * 2,
        1.05,
        Color.lerp(
          const Color(0xffffd38c),
          const Color(0xfffc719e),
          (y + 21) / 42,
        )!,
      );
    }
    c.restore();
    for (int layer = 0; layer < 3; layer++) {
      for (double x = 0; x < w;) {
        final bw = (3 + r.nextInt(7)) * u;
        final y = h - (4 + r.nextInt(16) + layer * 2) * u * (.55 + .65 * x / w);
        final color = const [
          Color(0xff634ba5),
          Color(0xff383565),
          Color(0xff121529),
        ][layer];
        rect(x, y, bw, h - y, color);
        if (r.nextBool()) rect(x + bw * .5, y - 4 * u, u, 4 * u, color);
        for (double a = x + u; a < x + bw - u; a += 2 * u) {
          for (double b = y + u; b < h; b += 2 * u) {
            if (r.nextInt(4) == 0) {
              rect(
                a,
                b,
                u,
                u,
                (r.nextBool() ? lilac : mint).withValues(alpha: .46),
              );
            }
          }
        }
        x += bw;
      }
    }
    c.save();
    c.translate(center - 11 * u, h * .44 - 10 * u + math.sin(phase * 2) * u);
    c.scale(u);
    const palette = {
      'd': Color(0xff10162d),
      'b': Color(0xff202746),
      'w': Color(0xffeffff9),
      'g': mint,
      'a': Color(0xff1db69f),
      'p': lilac,
      'y': sun,
    };
    for (final (row, line) in sprite.indexed) {
      for (var col = 0; col < line.length; col++) {
        final color = palette[line[col]];
        if (color != null) {
          rect(col.toDouble(), row.toDouble(), 1.05, 1.05, color);
        }
      }
    }
    for (int i = 0; i < 3; i++) {
      rect(8 + i * 2, 22, 2, 2 + math.sin(phase * 6 + i), i == 1 ? sun : mint);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Sky old) => old.clock != clock;
}
