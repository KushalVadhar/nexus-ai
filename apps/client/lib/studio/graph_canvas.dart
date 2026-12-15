import 'dart:ui' show PathMetric;
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'editor_graph.dart';
import 'arcade_art.dart';
import 'studio_api.dart';
import 'studio_controller.dart';

Color stepTint(String kind) => switch (kind) {
  'prompt' || 'transform' => lilac,
  'deduplicate' => const Color(0xff56e6b1),
  'output' => const Color(0xff87b1ff),
  'mock_llm' || 'llm' => sun,
  'validate' || 'condition' => const Color(0xffff91b3),
  _ => mint,
};
const accent = Color(0xff2554aa);
Color statusColor(String? status) => switch (status) {
  'completed' => accent,
  'failed' => Colors.red.shade700,
  'running' => Colors.blue,
  'cancelled' => Colors.orange,
  _ => Colors.blueGrey,
};
const tileSize = Size(204, 82);
Offset port(Offset origin, String outlet) =>
    origin +
    Offset(switch (outlet) {
      'true' => 46,
      'false' => 158,
      _ => 102,
    }, 82);

class GraphCanvas extends StatefulWidget {
  const GraphCanvas({
    super.key,
    required this.controller,
    required this.inspect,
    this.replaying = false,
  });
  final StudioController controller;
  final VoidCallback inspect;
  final bool replaying;
  @override
  State<GraphCanvas> createState() => GraphCanvasState();
}

class GraphCanvasState extends State<GraphCanvas> {
  StudioController get c => widget.controller;
  final plane = GlobalKey();

  Offset pan = const Offset(32, 20), anchor = Offset.zero;
  double zoom = 1, initialZoom = 1;
  bool snap = true, multi = false;
  String? source;
  String outlet = 'out';
  Offset? pointer, dragStart;
  final transient = <String, Offset>{}, original = <String, Offset>{};
  Size view = Size.zero;
  Map<String, Offset> get positions => {
    for (final (i, n) in c.nodes.indexed)
      n['id']: transient[n['id']] ?? nodePosition(n, i),
  };
  Offset world(Offset screen) => (screen - pan) / zoom;
  Offset local(Offset global) =>
      (plane.currentContext!.findRenderObject() as RenderBox).globalToLocal(
        global,
      );
  void scaleAt(Offset focus, double factor) {
    final point = world(focus);
    setState(() {
      zoom = (zoom * factor).clamp(.002, 3.5);
      pan = focus - point * zoom;
    });
  }

  Rect bounds(Map<String, Offset> points) => points.values
      .map((p) => p & tileSize)
      .reduce((a, b) => a.expandToInclude(b));
  void fit() {
    if (c.nodes.isEmpty || view.isEmpty) return;
    final r = bounds(positions).inflate(32);
    setState(() {
      zoom = math
          .min(view.width / r.width, view.height / r.height)
          .clamp(.002, 2);
      pan = view.center(Offset.zero) - r.center * zoom;
    });
  }

  void cancelInteraction() => setState(() {
    dragStart = null;
    source = null;
    pointer = null;
    transient.clear();
    original.clear();
  });
  void finishPort(String target) {
    if (source != null) {
      c.connect(source!, target, outlet);
      cancelInteraction();
    }
  }

  void startDrag(String id, Offset global) {
    if (c.busy) return;
    if (!c.selection.contains(id)) c.select(id, multiple: multi);
    dragStart = world(local(global));
    final p = positions;
    original
      ..clear()
      ..addEntries(p.entries.where((e) => c.selection.contains(e.key)));
  }

  void updateDrag(Offset global) {
    if (dragStart == null || c.busy) return;
    final delta = world(local(global)) - dragStart!;
    setState(() {
      for (final e in original.entries) {
        final p = e.value + delta;
        transient[e.key] = snap
            ? Offset((p.dx / 16).round() * 16.0, (p.dy / 16).round() * 16.0)
            : p;
      }
    });
  }

  void endDrag() {
    if (transient.isNotEmpty) c.move(Map.of(transient));
    dragStart = null;
    cancelInteraction();
  }

  Widget connector(String id, String side, Color color) {
    final input = side == 'in';
    return Tooltip(
      message: input ? 'Input port' : 'Connect $side',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: c.busy
            ? null
            : () {
                if (input) {
                  finishPort(id);
                } else {
                  setState(() {
                    source = id;
                    outlet = side;
                    pointer = port(positions[id]!, side);
                  });
                }
              },
        onPanStart: input || c.busy
            ? null
            : (d) => setState(() {
                source = id;
                outlet = side;
                pointer = world(local(d.globalPosition));
              }),
        onPanUpdate: input || c.busy
            ? null
            : (d) => setState(() => pointer = world(local(d.globalPosition))),
        onPanEnd: input || c.busy
            ? null
            : (_) {
                if (pointer != null) {
                  final targets = positions.entries.where(
                    (e) =>
                        c.nodes.any(
                          (n) => n['id'] == e.key && n['kind'] != 'input',
                        ) &&
                        (e.value + const Offset(102, 0) - pointer!).distance <
                            25 / zoom,
                  );
                  if (targets.isNotEmpty) {
                    finishPort(targets.first.key);
                    return;
                  }
                }
                cancelInteraction();
              },
        child: SizedBox(
          width: 42,
          height: 20,
          child: Center(
            child: side == 'true' || side == 'false'
                ? Text(side, style: TextStyle(color: color, fontSize: 11))
                : Icon(Icons.circle, size: 10, color: color),
          ),
        ),
      ),
    );
  }

  final _cache = <String, ({Object signature, Widget widget})>{};
  Widget cachedNode(
    Json n,
    int index,
    Offset pos,
    Map<String, String> statuses,
    ColorScheme colors,
  ) {
    final id = n['id'] as String;
    final signature = (
      pos,
      pan,
      zoom,
      n['kind'],
      n['label'],
      statuses[id],
      index,
      colors,
      c.selection.contains(id),
      c.busy,
      multi,
    );
    final saved = _cache[id];
    if (saved != null && saved.signature == signature) return saved.widget;
    final card = node(n, index, pos, statuses, colors);
    _cache[id] = (signature: signature, widget: card);
    return card;
  }

  Widget node(
    Json n,
    int index,
    Offset pos,
    Map<String, String> statuses,
    ColorScheme colors,
  ) {
    final id = n['id'] as String,
        kind = n['kind'] as String,
        status = statuses[id];
    final selected = c.selection.contains(id);
    final active = status == 'running';
    final tint = colors.brightness == Brightness.dark
        ? stepTint(kind)
        : colors.primary;
    final emphasis = active || selected;

    return Positioned(
      key: ValueKey(id),
      left: pos.dx * zoom + pan.dx,
      top: pos.dy * zoom + pan.dy,
      width: tileSize.width * zoom,
      height: (tileSize.height + 20) * zoom,
      child: FittedBox(
        alignment: Alignment.topLeft,
        fit: BoxFit.fill,
        child: SizedBox(
          width: 204,
          height: 102,
          child: Stack(
            children: [
              Positioned(
                top: 10,
                bottom: 10,
                left: 0,
                right: 0,
                child: RepaintBoundary(
                  child: Material(
                    color: Color.alphaBlend(
                      tint.withValues(alpha: emphasis ? .19 : .055),
                      colors.surface,
                    ),
                    elevation: active ? 14 : 0,
                    shadowColor: tint,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      side: BorderSide(
                        color: emphasis
                            ? tint
                            : tint.withValues(
                                alpha: status == 'completed' ? .72 : .34,
                              ),
                        width: emphasis ? 2.5 : 1.3,
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) => startDrag(id, d.globalPosition),
                      onPanUpdate: (d) => updateDrag(d.globalPosition),
                      onPanEnd: (_) => endDrag(),
                      onPanCancel: cancelInteraction,
                      child: InkWell(
                        onTap: () {
                          c.select(
                            id,
                            multiple:
                                multi ||
                                HardwareKeyboard.instance.isShiftPressed,
                          );
                          if (!multi &&
                              !HardwareKeyboard.instance.isShiftPressed) {
                            widget.inspect();
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tint.withValues(alpha: .15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          kindIcons[kind],
                                          size: 14,
                                          color: tint,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          index.toString().padLeft(2, '0'),
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: tint,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      kindNames[kind] ?? kind,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: tint,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (status == 'running')
                                    const SizedBox.square(
                                      dimension: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  else if (status != null)
                                    Tooltip(
                                      message: status,
                                      child: Icon(
                                        status == 'completed'
                                            ? Icons.check_circle
                                            : Icons.circle,
                                        size: 16,
                                        color: status == 'completed'
                                            ? tint
                                            : statusColor(status),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                n['label'],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (kind != 'input')
                Positioned(
                  left: 81,
                  top: 0,
                  child: connector(id, 'in', colors.primary),
                ),
              if (kind != 'output')
                for (final side
                    in (kind == 'condition'
                        ? ['true', 'out', 'false']
                        : ['out']))
                  Positioned(
                    left: port(Offset.zero, side).dx - 21,
                    top: 82,
                    child: connector(id, side, colors.primary),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      view = box.biggest;
      final points = positions,
          colors = Theme.of(context).colorScheme,
          statuses = c.statuses;
      final outputs = {
        for (final event in c.events.take(c.cursor))
          if (event['status'] == 'completed')
            event['node']: event['data']['output'],
      };
      final routes = c.edges.where((edge) {
        final outlet = edge['outlet'] ?? 'out';
        return statuses[edge['source']] == 'completed' &&
            (outlet == 'out' || outlet == outputs[edge['source']]);
      }).toList();
      final moving = routes
          .where((e) => statuses[e['target']] == 'running')
          .toList();
      final visible = Rect.fromPoints(
        world(Offset.zero),
        world(Offset(view.width, view.height)),
      ).inflate(110);
      Widget control(IconData icon, String label, VoidCallback click) =>
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: label,
            onPressed: click,
            icon: Icon(icon, size: 17),
          );
      _cache.removeWhere((id, _) => !points.containsKey(id));
      return DragTarget<String>(
        onWillAcceptWithDetails: (d) => !c.busy && registry.containsKey(d.data),
        onAcceptWithDetails: (d) =>
            c.addNode(d.data, at: world(local(d.offset))),
        builder: (_, _, _) => ClipRect(
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(
                  event,
                  (_) => scaleAt(
                    event.localPosition,
                    math.exp(-event.scrollDelta.dy * .002),
                  ),
                );
              }
            },
            child: Stack(
              key: plane,
              children: [
                Positioned.fill(
                  child: Listener(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (d) {
                        initialZoom = zoom;
                        anchor = world(d.localFocalPoint);
                      },
                      onScaleUpdate: (d) => setState(() {
                        zoom = (initialZoom * d.scale).clamp(.002, 3.5);
                        pan = d.localFocalPoint - anchor * zoom;
                      }),
                      onTapUp: (d) {
                        final p = world(d.localPosition);
                        for (final edge in c.edges) {
                          final path = edgePath(points, edge);
                          final metric = path.computeMetrics().first;
                          for (double x = 0; x < metric.length; x += 8 / zoom) {
                            if ((metric.getTangentForOffset(x)!.position - p)
                                    .distance <
                                9 / zoom) {
                              c.selectEdge(edge);
                              return;
                            }
                          }
                        }
                        cancelInteraction();
                      },
                      child: CustomPaint(
                        painter: GraphPainter(
                          points,
                          c.edges,
                          pan,
                          zoom,
                          colors,
                          c.selectedEdge,
                          routes.toSet(),
                          source == null
                              ? null
                              : port(points[source] ?? Offset.zero, outlet) +
                                    const Offset(0, 10),
                          pointer,
                        ),
                      ),
                    ),
                  ),
                ),
                if ((c.running || widget.replaying) &&
                    moving.isNotEmpty &&
                    !MediaQuery.disableAnimationsOf(context))
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: _Flow(
                          key: ValueKey((c.runId, c.cursor)),
                          paths: [
                            for (final edge in moving) edgePath(points, edge),
                          ],
                          pan: pan,
                          zoom: zoom,
                          color: colors.primary,
                        ),
                      ),
                    ),
                  ),
                for (final (i, n) in c.nodes.indexed)
                  if (visible.overlaps(points[n['id']]! & tileSize))
                    cachedNode(n, i + 1, points[n['id']]!, statuses, colors),
                Positioned(
                  left: 6,
                  top: 5,
                  right: 6,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 1,
                      borderRadius: BorderRadius.circular(8),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            control(
                              Icons.zoom_out,
                              'Zoom out',
                              () => scaleAt(view.center(Offset.zero), 1 / 1.2),
                            ),
                            control(
                              Icons.zoom_in,
                              'Zoom in',
                              () => scaleAt(view.center(Offset.zero), 1.2),
                            ),
                            control(Icons.fit_screen, 'Fit workflow', fit),
                            control(
                              Icons.center_focus_strong,
                              'Reset viewport',
                              () => setState(() {
                                zoom = 1;
                                pan = const Offset(32, 20);
                              }),
                            ),
                            control(
                              snap ? Icons.grid_on : Icons.grid_off,
                              'Toggle grid snapping',
                              () => setState(() => snap = !snap),
                            ),
                            control(
                              multi
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank,
                              'Toggle multiple selection',
                              () => setState(() => multi = !multi),
                            ),
                            if (!c.busy)
                              control(
                                Icons.account_tree,
                                'Automatic layout',
                                () {
                                  c.autoLayout();
                                  fit();
                                },
                              ),
                            if (!c.busy)
                              control(
                                Icons.delete_outline,
                                'Delete selection',
                                c.removeSelected,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (points.isNotEmpty && view.height > 210)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Semantics(
                      label: 'Workflow minimap',
                      child: GestureDetector(
                        onTapDown: (d) {
                          final r = bounds(points).inflate(80);
                          final target = Offset(
                            r.left + d.localPosition.dx * r.width / 108,
                            r.top + d.localPosition.dy * r.height / 66,
                          );
                          setState(
                            () =>
                                pan = view.center(Offset.zero) - target * zoom,
                          );
                        },
                        child: CustomPaint(
                          size: const Size(108, 66),
                          painter: MiniPainter(
                            points,
                            bounds(points).inflate(80),
                            visible.deflate(110),
                            colors,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Path curve(Offset a, Offset b) {
  if (b.dy > a.dy && (b.dx - a.dx).abs() > 100) {
    final mid = (a.dy + b.dy) / 2;
    final radius = math.min(18.0, (mid - a.dy) * .9);
    final sign = (b.dx - a.dx).sign;
    return Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(a.dx, mid - radius)
      ..quadraticBezierTo(a.dx, mid, a.dx + radius * sign, mid)
      ..lineTo(b.dx - radius * sign, mid)
      ..quadraticBezierTo(b.dx, mid, b.dx, mid + radius)
      ..lineTo(b.dx, b.dy);
  }
  final bend = math.max(40.0, (a.dy - b.dy).abs() * .4);
  return Path()
    ..moveTo(a.dx, a.dy)
    ..cubicTo(a.dx, a.dy + bend, b.dx, b.dy - bend, b.dx, b.dy);
}

Path edgePath(Map<String, Offset> points, Json e) => curve(
  port(points[e['source']]!, e['outlet'] ?? 'out') + const Offset(0, 10),
  points[e['target']]! + const Offset(102, 10),
);

class GraphPainter extends CustomPainter {
  GraphPainter(
    this.points,
    this.edges,
    this.pan,
    this.zoom,
    this.colors,
    this.selected,
    this.routes,
    this.from,
    this.to,
  );
  final Map<String, Offset> points;
  final List<Json> edges;
  final Offset pan;
  final double zoom;
  final ColorScheme colors;
  final Json? selected;
  final Set<Json> routes;
  final Offset? from, to;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(
      colors.brightness == Brightness.dark
          ? const Color(0xff0c142d)
          : colors.surfaceContainerLow,
      BlendMode.src,
    );
    if (colors.brightness == Brightness.dark) {
      final area = Offset.zero & size;
      canvas.drawRect(
        area,
        Paint()
          ..shader = const RadialGradient(
            radius: .8,
            colors: [Color(0xff1c2750), Color(0xff0a1125)],
          ).createShader(area),
      );
    }
    final dots = Paint()..color = colors.outlineVariant;
    final step = math.max(12.0, 24 * zoom);
    for (double x = pan.dx % step; x < size.width; x += step) {
      for (double y = pan.dy % step; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1, dots);
      }
    }
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final e in edges) {
      line.color = e == selected
          ? colors.tertiary
          : routes.contains(e)
          ? colors.primary
          : colors.outline;
      final p = edgePath(points, e);
      if (routes.contains(e)) {
        canvas.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 9
            ..color = line.color.withValues(alpha: .10),
        );
      }
      line.strokeWidth = routes.contains(e) ? 3 : 1.7;
      canvas.drawPath(p, line);
      final b = points[e['target']]! + const Offset(102, 10);
      canvas.drawPath(
        Path()
          ..moveTo(b.dx - 4, b.dy - 7)
          ..lineTo(b.dx, b.dy)
          ..lineTo(b.dx + 4, b.dy - 7),
        line,
      );
    }
    if (from != null && to != null) {
      canvas.drawPath(curve(from!, to!), line..color = colors.primary);
    }
  }

  @override
  bool shouldRepaint(GraphPainter old) => true;
}

class MiniPainter extends CustomPainter {
  MiniPainter(this.points, this.bounds, this.viewport, this.colors);
  final Map<String, Offset> points;
  final Rect bounds, viewport;
  final ColorScheme colors;
  @override
  void paint(Canvas c, Size s) {
    c.clipRect(Offset.zero & s);
    c.drawColor(colors.surfaceContainerHighest, BlendMode.src);
    c.scale(s.width / bounds.width, s.height / bounds.height);
    c.translate(-bounds.left, -bounds.top);
    final fill = Paint()..color = colors.primary;
    for (final p in points.values) {
      c.drawRect(p & tileSize, fill);
    }
    c.drawRect(
      viewport,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
  }

  @override
  bool shouldRepaint(MiniPainter old) => true;
}

class _Flow extends StatefulWidget {
  const _Flow({
    super.key,
    required this.paths,
    required this.pan,
    required this.zoom,
    required this.color,
  });
  final List<Path> paths;
  final Offset pan;
  final double zoom;
  final Color color;
  @override
  State<_Flow> createState() => _FlowState();
}

class _FlowState extends State<_Flow> with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 760),
  )..repeat();
  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _Packets(widget, clock));
}

class _Packets extends CustomPainter {
  _Packets(this.flow, this.clock)
    : metrics = flow.paths.expand((path) => path.computeMetrics()).toList(),
      super(repaint: clock);
  final _Flow flow;
  final Animation<double> clock;
  final List<PathMetric> metrics;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(flow.pan.dx, flow.pan.dy);
    canvas.scale(flow.zoom);
    final paint = Paint();
    for (final path in metrics) {
      for (int i = 5; i >= 0; i--) {
        final t = clock.value - i * .05;
        if (t < 0) continue;
        final point = path.getTangentForOffset(path.length * t)?.position;
        if (point == null) continue;
        if (i == 0) {
          canvas.drawCircle(
            point,
            10,
            paint..color = flow.color.withValues(alpha: .24),
          );
        }
        canvas.drawCircle(
          point,
          5 - i * .65,
          paint..color = flow.color.withValues(alpha: 1 - i * .16),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Packets old) => true;
}
