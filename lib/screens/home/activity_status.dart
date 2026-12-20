part of 'home_screen.dart';

/// Home's only listener to activity changes. This is not a route or a deck
/// card: neither starting a load nor clearing one should wake the display.
class ActivityStatus extends ConsumerStatefulWidget {
  const ActivityStatus({super.key});

  @override
  ActivityStatusState createState() => ActivityStatusState();
}

class ActivityStatusState extends ConsumerState<ActivityStatus> {
  bool _expanded = false;

  void collapse() {
    if (_expanded) setState(() => _expanded = false);
  }

  Future<void> _hide(RunningActivity item) async {
    final saved = await ref.read(activityServiceProvider).hide(item);
    if (!saved && mounted) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Could not save this hide. Please try again.',
            type: ToastType.error,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(activityServiceProvider).visible;
    if (items.isEmpty) {
      _expanded = false;
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final colors = context.yahkColors;
        final backing = BoxDecoration(
          color: colors.calendar.glanceCard.withValues(alpha: 0.63),
          borderRadius: BorderRadius.circular(20),
        );
        final name = DefaultTextStyle.of(context).style.copyWith(
          color: colors.text,
          fontSize: 21,
          height: 1.2,
          fontWeight: FontWeight.w600,
          shadows: _textShadows,
        );
        // theme-exempt: approved mint against the fixed Classic photo scrim.
        const mint = Color(0xFF97F1DB);
        final state = name.copyWith(
          color: mint,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        );
        Size measure(String text, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final size = painter.size;
          painter.dispose();
          return size;
        }

        final running = measure('Running', state);
        final total = measure('+${items.length}', name);
        final countWidth = math.max(72.0, total.width.ceilToDouble() + 16);
        final countHeight = math.max(64.0, total.height + 12);
        final height = math.max(64.0, total.height + running.height + 14);
        final textWidth = math.max(180.0, running.width.ceilToDouble());
        const leading = 56.0;
        const hideWidth = 50.0;
        const gap = 10.0;
        final width = constraints.maxWidth;
        if (width < countWidth || constraints.maxHeight < countHeight) {
          return const SizedBox.shrink();
        }
        var shown = height <= constraints.maxHeight
            ? math.min(2, items.length)
            : 0;
        while (shown > 0) {
          final rowWidth =
              shown * (leading + textWidth + hideWidth) +
              (shown - 1) * gap +
              (shown < items.length ? gap + countWidth : 0);
          if (rowWidth <= width) break;
          shown--;
        }

        void expand() => setState(() => _expanded = true);

        Widget entry(RunningActivity item) {
          final rule = item.rule;
          final description = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rule.label,
                style: name,
                maxLines: _expanded ? null : 1,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
              Text('Running', style: state),
            ],
          );
          return Container(
            // A pointer down on a retiring load cannot finish on its successor.
            key: ValueKey((rule.id, item.generation)),
            height: _expanded ? null : height,
            padding: _expanded ? const EdgeInsets.symmetric(vertical: 8) : null,
            decoration: backing,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!_expanded || width >= leading + hideWidth + 100)
                  SizedBox(
                    width: leading,
                    child: Center(
                      child: rule.icon == 'activity'
                          ? const Icon(
                              Icons.monitor_heart_outlined,
                              size: 32,
                              color: mint,
                              shadows: _iconShadows,
                            )
                          : CustomPaint(
                              size: const Size.square(32),
                              painter: _MachineGlyph(
                                rule.icon == 'dryer',
                                mint,
                              ),
                            ),
                    ),
                  ),
                if (_expanded)
                  Expanded(child: description)
                else
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      onTap: expand,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        height: height,
                        constraints: BoxConstraints(maxWidth: textWidth),
                        child: Center(widthFactor: 1, child: description),
                      ),
                    ),
                  ),
                SizedBox(
                  width: hideWidth,
                  height: 48,
                  child: IconButton(
                    onPressed: () => _hide(item),
                    icon: Icon(
                      Icons.close,
                      semanticLabel: 'Hide ${rule.label} for this cycle',
                      color: colors.text,
                      shadows: _iconShadows,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final remaining = items.length - shown;
        return Listener(
          onPointerDown: (_) =>
              ref.read(idleControllerProvider).onUserActivity(),
          child: _expanded
              ? TapRegion(
                  onTapOutside: (_) => collapse(),
                  child: SizedBox(
                    width: math.min(480, width),
                    child: ListView.separated(
                      primary: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: items.length,
                      itemBuilder: (_, index) => entry(items[index]),
                      separatorBuilder: (_, _) => const SizedBox(height: gap),
                    ),
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: gap,
                  children: [
                    for (final item in items.take(shown)) entry(item),
                    if (remaining > 0)
                      Semantics(
                        button: true,
                        label: 'Show all ${items.length} running activities',
                        child: GestureDetector(
                          onTap: expand,
                          child: Container(
                            width: countWidth,
                            height: shown == 0 ? countHeight : height,
                            alignment: Alignment.center,
                            decoration: backing,
                            child: Text('+$remaining', style: name),
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

/// A drum with water or rising heat; Material's dry-cleaning glyph is a hanger.
class _MachineGlyph extends CustomPainter {
  const _MachineGlyph(this.dryer, this.color);

  final bool dryer;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(4, 2, 24, 28),
          const Radius.circular(3),
        ),
      )
      ..moveTo(8, 6)
      ..lineTo(12, 6)
      ..addOval(Rect.fromCircle(center: const Offset(16, 18), radius: 7.5));
    if (dryer) {
      for (final x in [14.0, 18.0]) {
        path
          ..moveTo(x, 21)
          ..cubicTo(x + 3, 18, x - 3, 18, x, 15);
      }
    } else {
      path
        ..moveTo(9, 18)
        ..cubicTo(15, 13, 17, 23, 23, 18);
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final shadow = _iconShadows.last;
    canvas.drawPath(
      path.shift(shadow.offset),
      stroke
        ..color = shadow.color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadow.blurSigma),
    );
    canvas.drawPath(
      path,
      stroke
        ..color = color
        ..maskFilter = null,
    );
  }

  @override
  bool shouldRepaint(_MachineGlyph oldDelegate) =>
      oldDelegate.dryer != dryer || oldDelegate.color != color;
}
