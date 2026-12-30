import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Shows one [page] at a time, made by [builder]. When it changes, everything
/// in a [SideFly] takes off to the side one moves away from, and what is new
/// lands from the other side; the rest of the page changes at once.
///
/// It is the « Fusée » of the headers (`flight.dart` of poul_commun), sideways.
class SidePages<T extends Comparable<T>> extends StatefulWidget {
  const SidePages({super.key, required this.page, required this.builder});

  final T page;
  final Widget Function(BuildContext context, T page) builder;

  @override
  State<SidePages<T>> createState() => _SidePagesState<T>();
}

class _SidePagesState<T extends Comparable<T>> extends State<SidePages<T>>
    with TickerProviderStateMixin {
  late SidePage<T> _here;

  /// Pages whose events are still in the air, the oldest first.
  final _gone = <SidePage<T>>[];

  @override
  void initState() {
    super.initState();
    _here = SidePage(widget.page, this)..landing.value = 1;
  }

  @override
  void didUpdateWidget(SidePages<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final way = widget.page.compareTo(oldWidget.page).sign;
    if (way == 0) return;
    final left = _here;
    // The keys of the calendar go on working from outside the pages.
    if (left.focus.hasFocus) Focus.maybeOf(context)?.requestFocus();
    _here = SidePage(widget.page, this)..from = way;
    _gone.add(left);
    // Pages turned faster than they fly.
    if (_gone.length > 2) _gone.removeAt(0).dispose();
    left.leave(way).whenCompleteOrCancel(() {
      if (!mounted || !_gone.remove(left)) return;
      setState(left.dispose);
      if (_gone.isEmpty) _here.settle();
    });
  }

  @override
  void dispose() {
    for (final page in [..._gone, _here]) {
      page.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final calm = MediaQuery.disableAnimationsOf(context);
    Widget show(SidePage<T> page) => _PageScope(
      key: ObjectKey(page),
      page: page..calm = calm,
      child: Focus(
        focusNode: page.focus,
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        child: _Deck(
          page: page,
          child: RepaintBoundary(
            child: Builder(
              builder: (context) => widget.builder(context, page.value),
            ),
          ),
        ),
      ),
    );
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          show(_here),
          for (final page in _gone)
            IgnorePointer(
              key: ObjectKey(page),
              child: ExcludeSemantics(child: ExcludeFocus(child: show(page))),
            ),
        ],
      ),
    );
  }
}

/// A page and where its events are: landing, on the ground, or leaving.
class SidePage<T> {
  SidePage(this.value, TickerProvider ticker)
    : landing = AnimationController(vsync: ticker, duration: _down),
      leaving = AnimationController(vsync: ticker, duration: _up);

  // Up at once: these events are already over the days of another month.
  static const _up = Duration(milliseconds: 460),
      _down = Duration(milliseconds: 620);

  final T value;
  final AnimationController landing, leaving;
  final focus = FocusNode(debugLabel: 'page');

  /// 1 when one goes forward: they come from the right, and leave to the left.
  int from = 0, to = 0;
  bool calm = false, _started = false;

  bool get onTheGround => landing.value == 1 && leaving.value == 0;

  /// The events are there: they may be read after the page is shown.
  void land() {
    if (_started || from == 0) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (to == 0) landing.forward();
    });
  }

  /// Nothing had to land: what is added from now on is simply there.
  void settle() {
    if (_started) return;
    _started = true;
    landing.value = 1;
  }

  TickerFuture leave(int way) {
    to = way;
    // Turned before they had landed: they leave from where they are.
    landing.stop();
    return leaving.forward();
  }

  void dispose() {
    landing.dispose();
    leaving.dispose();
    focus.dispose();
  }
}

class _PageScope extends InheritedWidget {
  const _PageScope({super.key, required this.page, required super.child});
  final SidePage<Object?> page;
  @override
  bool updateShouldNotify(_PageScope old) => old.page != page;
}

/// Paints what is in the air over the page, and only that once it is gone.
class _Deck extends SingleChildRenderObjectWidget {
  const _Deck({required this.page, required super.child});
  final SidePage<Object?> page;
  @override
  _RenderDeck createRenderObject(BuildContext context) => _RenderDeck(page);
}

class _RenderDeck extends RenderProxyBox {
  _RenderDeck(this.page);

  final SidePage<Object?> page;
  final flights = <RenderSideFly>{};
  bool _onTheGround = true;

  void _move() {
    markNeedsPaint();
    if (page.onTheGround == _onTheGround) return;
    _onTheGround = page.onTheGround;
    for (final flight in flights) {
      flight.markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _onTheGround = page.onTheGround;
    page.landing.addListener(_move);
    page.leaving.addListener(_move);
  }

  @override
  void detach() {
    page.landing.removeListener(_move);
    page.leaving.removeListener(_move);
    super.detach();
  }

  // The page itself is not painted again at each frame.
  @override
  bool get isRepaintBoundary => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (page.to == 0) super.paint(context, offset);
    if (page.onTheGround || flights.isEmpty) return;
    // Together, rather than a layer for each of them.
    final opacity = page.calm
        ? min(page.landing.value * 5, 1 - min(page.leaving.value * 5, 1))
        : 1 - ((page.leaving.value - .55) / .35).clamp(0, 1);
    context.pushOpacity(offset, (opacity * 255).round(), (context, offset) {
      for (final flight in flights) {
        final place = MatrixUtils.transformPoint(
          flight.getTransformTo(this),
          Offset.zero,
        );
        flight.paintInTheAir(context, offset + place, place, size.width);
      }
    });
  }
}

/// An event of a page of [SidePages]: it flies when the page changes.
class SideFly extends SingleChildRenderObjectWidget {
  const SideFly({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderSideFly(
    context.dependOnInheritedWidgetOfExactType<_PageScope>()!.page,
  );
}

/// Where an event is in its flight. [x] is a share of the width of the page,
/// [back] and [y] are pixels; [back] is away from where it goes.
typedef _Pose = ({
  double at,
  double x,
  double back,
  double y,
  double turn,
  double wide,
  double high,
});

/// An event on its page. It is touched where it lands, even in the air.
class RenderSideFly extends RenderProxyBox {
  RenderSideFly(this._page);

  final SidePage<Object?> _page;
  _RenderDeck? _deck;
  Matrix4? _moved;

  bool get inTheAir => !_page.onTheGround;

  /// The middle of what is seen on the screen.
  @visibleForTesting
  Offset get seenAt {
    final middle = size.center(Offset.zero);
    final moved = inTheAir ? _moved : null;
    return localToGlobal(
      moved == null ? middle : MatrixUtils.transformPoint(moved, middle),
    );
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    RenderObject? o = parent;
    while (o != null && o is! _RenderDeck) {
      o = o.parent;
    }
    _deck = (o as _RenderDeck?)?..flights.add(this);
    _page.land();
  }

  @override
  void detach() {
    _deck?.flights.remove(this);
    _deck = null;
    super.detach();
  }

  // It takes a run-up, then shoots off; on landing it bounces once.
  static const _off = <_Pose>[
    (at: 0, x: 0, back: 0, y: 0, turn: 0, wide: 1, high: 1),
    (at: .1, x: 0, back: 4, y: 1, turn: 0, wide: .96, high: 1.04),
    (at: .45, x: .32, back: 0, y: -12, turn: 5, wide: .92, high: .9),
    (at: 1, x: 1.05, back: 0, y: -30, turn: 9, wide: .75, high: .75),
  ];
  static const _down = <_Pose>[
    (at: 0, x: 1.05, back: 0, y: -30, turn: 9, wide: .75, high: .75),
    (at: .45, x: .3, back: 0, y: -11, turn: 5, wide: .92, high: .9),
    (at: .7, x: 0, back: -5, y: 1, turn: 0, wide: .95, high: 1.05),
    (at: .86, x: 0, back: 2, y: 0, turn: 0, wide: 1.02, high: .97),
    (at: 1, x: 0, back: 0, y: 0, turn: 0, wide: 1, high: 1),
  ];

  /// The part of a flight that one event takes: the others wait for their turn,
  /// those in front first.
  static const _one = .8;

  /// One goes [way]: to the left when it is 1. [t] is its own time.
  Matrix4 _pose(List<_Pose> poses, double t, int way, double width, bool up) {
    final next = poses.indexWhere((p) => p.at >= t).clamp(1, poses.length - 1);
    final a = poses[next - 1], b = poses[next];
    final k = ((t - a.at) / (b.at - a.at)).clamp(0.0, 1.0);
    double mix(double from, double to) => from + (to - from) * k;
    final x = size.width / 2, y = size.height / 2;
    // Up, it goes away from its place; down, it comes to it.
    final side = up ? -way : way;
    return Matrix4.translationValues(
        x + side * mix(a.x, b.x) * width + way * mix(a.back, b.back),
        y + mix(a.y, b.y),
        0,
      )
      // Its nose up when it leaves, down when it comes.
      ..rotateZ((up ? way : -way) * mix(a.turn, b.turn) * pi / 180)
      ..scaleByDouble(mix(a.wide, b.wide), mix(a.high, b.high), 1, 1)
      ..translateByDouble(-x, -y, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_deck == null || _page.onTheGround) super.paint(context, offset);
  }

  void paintInTheAir(
    PaintingContext context,
    Offset offset,
    Offset place,
    double width,
  ) {
    if (_page.calm) return super.paint(context, offset);
    double own(double t, int way) {
      final middle = ((place.dx + size.width / 2) / width).clamp(0.0, 1.0);
      final wait = (way > 0 ? middle : 1 - middle) * (1 - _one);
      return ((t - wait) / _one).clamp(0.0, 1.0);
    }

    final move = Matrix4.identity();
    if (_page.to != 0) {
      final t = own(_page.leaving.value, _page.to);
      move.multiply(_pose(_off, t, _page.to, width, true));
    }
    if (_page.landing.value < 1) {
      final t = Curves.easeOut.transform(own(_page.landing.value, _page.from));
      move.multiply(_pose(_down, t, _page.from, width, false));
    }
    _moved = move;
    context.pushTransform(needsCompositing, offset, move, super.paint);
  }
}
