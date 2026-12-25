import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:live_darbar/src/core/motion.dart';
import 'package:live_darbar/src/core/palette.dart';

/// Anything tappable that is bigger than an icon.
///
/// It sinks to 97% on touch-down, not on release, so the screen answers the
/// finger in the same frame. The scale is a spring, not a fixed curve. A spring
/// starts from wherever the target is and from the speed it has, so a quick tap
/// that lifts mid-sink turns smoothly, and a second press during the spring
/// back follows from where the target is. Release springs back slower than the
/// press, with a hair of bounce, because the press is the person acting and the
/// release is the interface settling. Drag off the target and it lifts again
/// without firing, the way a real button does.
///
/// A small target barely moves at 97%: a 32 point circle shrinks by 1 point.
/// Put a [PressFill] inside it and the surface also eases to a lighter colour,
/// a change the thumb does not hide. A row that sits in a group takes [scale]
/// 1 and the fill alone.
///
/// A keyboard reaches it too: Tab moves to it, a gold ring shows where the
/// focus is, and Enter or Space taps it. Touch never shows the ring.
///
/// Under Reduce Motion the scale becomes a small dim: the feedback stays, the
/// movement goes. With no scale there is no movement to swap, so the fill is
/// all the feedback and nothing dims.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.semanticValue,
    this.selected,
    this.inMutuallyExclusiveGroup = false,
    this.scale = Motion.pressScale,
    this.focusRadius = 17,
    this.focusInside = false,
    this.liveRegion = false,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// What the screen reader says. When it is set, hide the visible text from
  /// the reader (with [ExcludeSemantics]) or the text is read a second time.
  final String? semanticLabel;

  /// The current setting of a control, which the screen reader says after the
  /// label: "Sound quality, Automatic".
  final String? semanticValue;

  /// Whether this is the chosen one of several, for the screen reader. Null
  /// means the target is not a choice and has no selected state.
  final bool? selected;

  /// Set on each target of a group of which exactly one is [selected].
  final bool inMutuallyExclusiveGroup;
  final double scale;

  /// The corner radius of the keyboard focus ring: the target's own radius
  /// plus the 3 points it stands off. The default fits a control of 14.
  final double focusRadius;

  /// Draws the ring inside the target, for a row that its group clips. A row
  /// with [scale] 1 has it inside already.
  final bool focusInside;

  /// Set while [semanticLabel] reports the result of the tap, so the screen
  /// reader says it when it changes.
  final bool liveRegion;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  bool _down = false;

  final _focus = FocusNode(debugLabel: 'Pressable');

  /// The platform shows focus now: a keyboard moved it, not a touch.
  bool _highlight = false;

  /// Whether to draw the ring. A target can hold another, as the hero holds
  /// its play button, and only the one that has the focus itself shows it.
  bool _ring = false;

  void _syncRing() {
    final ring = _highlight && _focus.hasPrimaryFocus;
    if (ring != _ring && mounted) setState(() => _ring = ring);
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_syncRing);
  }

  /// The scale itself. The controller's value is the scale, and a spring
  /// drives it, so [_retarget] can start a new spring from the current value
  /// and speed at any moment.
  late final AnimationController _scale = AnimationController(
    vsync: this,
    value: 1,
    lowerBound: 0.5,
    upperBound: 1.5,
  );

  void _set(bool down) {
    if (_down == down) return;
    setState(() => _down = down);
    _retarget();
  }

  bool get _pressed => _down && widget.onTap != null;

  /// Springs from here, at this speed, to the scale the target should have.
  void _retarget() {
    // Reduce Motion shows a dim, not a scale, so there is nothing to spring.
    if (Motion.reduced(context)) {
      _scale.value = 1;
      return;
    }
    final target = _pressed ? widget.scale : 1.0;
    if (_scale.value == target && !_scale.isAnimating) return;
    _scale.animateWith(
      SpringSimulation(
        _pressed ? Motion.pressSpring : Motion.releaseSpring,
        _scale.value,
        target,
        _scale.velocity,
        // At rest the scale is exactly 1, not 0.9995, which would soften the
        // edges of everything inside.
        snapToEnd: true,
        tolerance: const Tolerance(distance: 0.0005, velocity: 0.005),
      ),
    );
  }

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A target turned off mid-press never gets its release.
    if (widget.onTap == null) _down = false;
    final switched = (oldWidget.onTap == null) != (widget.onTap == null);
    if (switched || oldWidget.scale != widget.scale) _retarget();
  }

  @override
  void dispose() {
    _focus.dispose();
    _scale.dispose();
    super.dispose();
  }

  /// Enter and Space. The web sends [ButtonActivateIntent] for Enter, and every
  /// other case is an [ActivateIntent].
  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => widget.onTap?.call(),
    ),
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: (_) => widget.onTap?.call(),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final reduced = Motion.reduced(context);
    final pressed = _pressed;

    Widget child = widget.child;
    child = _PressScope(pressed: pressed, child: child);
    child = reduced
        ? (widget.scale < 1
            ? AnimatedOpacity(
                opacity: pressed ? 0.7 : 1,
                duration: Motion.press,
                curve: Motion.easeOut,
                child: child,
              )
            : child)
        : ScaleTransition(scale: _scale, child: child);
    child = CustomPaint(
      foregroundPainter: _ring && enabled
          // A row in a group is clipped by the group, so its ring goes inside.
          ? _FocusRing(
              inside: widget.focusInside || widget.scale == 1,
              radius: widget.focusRadius,
            )
          : null,
      child: child,
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      selected: widget.selected,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      liveRegion: widget.liveRegion,
      child: FocusableActionDetector(
        enabled: enabled,
        actions: _actions,
        focusNode: _focus,
        onShowFocusHighlight: (show) {
          _highlight = show;
          _syncRing();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => _set(true) : null,
          onTapUp: enabled ? (_) => _set(false) : null,
          // Null when off: any tap handler makes a recognizer, and a recognizer
          // gives the screen reader a tap action on a button that is disabled.
          onTapCancel: enabled ? () => _set(false) : null,
          onTap: widget.onTap,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The keyboard focus ring: 2 points of gold, 2 points outside the target, or
/// just [inside] it. It is painted, so it takes no room and nothing moves when
/// it shows.
class _FocusRing extends CustomPainter {
  const _FocusRing({required this.inside, required this.radius});

  final bool inside;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Palette.gold;
    final rect = (Offset.zero & size).inflate(inside ? -3 : 3);
    // The play and skip buttons are round.
    if (size.width == size.height) return canvas.drawOval(rect, paint);
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        rect,
        // As round as a control, and no rounder than the target is high.
        Radius.circular(math.min(radius, rect.shortestSide / 2)),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_FocusRing oldDelegate) =>
      oldDelegate.inside != inside || oldDelegate.radius != radius;
}

/// Tells [PressFill] whether the [Pressable] around it is held.
class _PressScope extends InheritedWidget {
  const _PressScope({required this.pressed, required super.child});

  final bool pressed;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PressScope>()?.pressed ??
      false;

  @override
  bool updateShouldNotify(_PressScope oldWidget) =>
      pressed != oldWidget.pressed;
}

/// A surface that eases to [pressedColor] while the [Pressable] around it is
/// held: in over [Motion.press] on touch-down, out over [Motion.quick] on
/// release, on [Motion.easeOut].
///
/// With no [color] it is clear when idle, in the same hue as [pressedColor] so
/// the fade does not pass through black. Give [shape] to round it; the default
/// is a plain rectangle, for a row that an outer clip rounds.
///
/// It animates the colour alone and paints the shape's border inside its own
/// bounds, as a [DecoratedBox] does, so [child] keeps the full size.
class PressFill extends StatelessWidget {
  const PressFill({
    super.key,
    required this.pressedColor,
    this.color,
    this.shape = const RoundedRectangleBorder(),
    this.child,
  });

  final Color pressedColor;
  final Color? color;
  final ShapeBorder shape;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final pressed = _PressScope.of(context);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(
        end: pressed ? pressedColor : color ?? pressedColor.withAlpha(0),
      ),
      duration: pressed ? Motion.press : Motion.quick,
      curve: Motion.easeOut,
      child: child,
      builder: (context, fill, child) => DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: child,
      ),
    );
  }
}
