// Design tokens: "ink", the dark sibling of Co-note's paper & ink.
//
// Warm near-black for the window, chalk for text, one highlighter lime for
// what is *on*, and a hot vermilion kept for the few things that are allowed
// to shout - an overdue task, a stale one, a pile of thoughts. Everything else
// is quiet on purpose, so that those are seen. Two faces with one job each:
// Plus Jakarta Sans for what you read and press (semibold for names and
// headlines - no serif), Geist Mono for numbers and labels.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

class T {
  /// The window: Co-note's ink, translucent over the desktop's acrylic.
  static const bg = Color(0xE8171613);
  static const bgSolid = Color(0xFF171613);

  /// A raised surface on [bg] - a menu, a sheet, a card that is not a
  /// workspace's. Co-note's ink-2.
  static const raised = Color(0xFF221F1B);

  /// What the translucent window is laid on in a browser, which has no
  /// frosted desktop behind it.
  static const webBackdrop = Color(0xFF0E0D0B);

  /// The untinted window over [webBackdrop]: the web page's own background
  /// and theme-color, which is what an iPhone paints the strip round the
  /// clock with. web/index.html carries the same value as a literal; keep
  /// the two together.
  static final webPage = Color.alphaBlend(bg, webBackdrop);
  static const surface = Color(0x0AF4F0E7);

  /// A run of rows set on one plain rounded block - the list's tasks, a
  /// section of the overdue list. No border and no rules inside: the block
  /// is the edge (Marco, 2026-12-12).
  static const card = Color(0x0FF4F0E7);
  static const surfaceHover = Color(0x14F4F0E7);

  /// Chalk: Co-note's paper, as ink on the dark window.
  static const text = Color(0xFFF1ECE2);
  static const muted = Color(0xFF9A9385);

  /// Below [muted]: rules, a placeholder, a tick box at rest.
  static const faint = Color(0xFF5E584E);

  /// What is *on*: the selected thing, the primary action, focus. Chalk,
  /// a shade off [text] - the look is monochrome, and colour is kept for
  /// workspaces and for [warn]. (It was a highlighter lime; Marco did not
  /// want a neon on the ＋, 2026-12-12.) Never a state that needs
  /// attention; that is [warn].
  static const accent = Color(0xFFE8E3D9);

  /// Destructive, and **only** destructive - delete, revoke, a failed sync.
  static const danger = Color(0xFFE5484D);

  /// The loud one: an overdue reminder, a task left too long, a pile of
  /// thoughts at its peak. Co-note's vermilion. It is the colour that is
  /// allowed to blink, and it is kept off everything else so that it still
  /// means something when it does.
  static const warn = Color(0xFFFF6A3D);

  /// Something worked - a sync test that reached the server, a setting that
  /// took.
  static const ok = Color(0xFF8FD3A6);

  /// The flagged task's bar: Co-note's amber, a mark you chose rather
  /// than an alarm.
  static const flagged = Color(0xFFF2B33D);

  /// **The** corner radius. One number, everywhere - the window, the sheets,
  /// the rows, the fields, the pills.
  ///
  /// There were six (14, 9, 8, 7, 6, 20) with no rule for which belonged
  /// where, which is the kind of thing nobody can name and everybody reads as
  /// unconsidered. Anything that genuinely wants a different shape wants a
  /// *shape* - a circle for the tick box, a stadium for a chip - and says so
  /// with `BoxShape` or a pill radius rather than by picking a fourth number.
  static const radius = 10.0;

  // ---- The spacing scale ----
  //
  // Every padding, margin and gap in the widget is one of these five numbers.
  // They were picked per widget before (6/7 on a row, 9/5/7/5 on a workspace
  // pill, 8/4 in the title bar, 4/5/5 in a menu), which is why nothing lined
  // up with anything: a 1px difference between two paddings is invisible on
  // its own and, repeated down a column, is exactly what makes a layout feel
  // approximate.
  //
  // Four rather than eight steps, because this is a 340px window - the two
  // large ones exist for the gap *between* regions, not inside them.

  /// Between two things that belong to each other - an icon and its label.
  static const s1 = 4.0;

  /// The default gap inside a row or a control.
  static const s2 = 8.0;

  /// The window gutter, and the padding inside a row.
  static const s3 = 12.0;

  /// Between two regions that are not the same thing.
  static const s4 = 16.0;

  /// Standoff at the top or bottom of a panel.
  static const s5 = 24.0;

  // ---- The type scale ----
  //
  // Four sizes and two weights. There were six sizes between 10.5 and 15,
  // which is too close together to make a hierarchy and too many to be one -
  // 13 and 13.5 sat next to each other in the same window and only one of
  // them could have been deliberate.
  //
  // Weight 600 is gone entirely. What it was doing - saying "this is the
  // label of the thing you are in" - is done by [wMedium] plus the colour it
  // already had, and a 600 at 12px in Segoe UI Variable Text is a smear
  // rather than an emphasis.

  /// The title bar, a task's title, the add field. What you read.
  static const fsBody = 14.0;

  /// The workspace bar and the view bar. What you navigate by.
  static const fsLabel = 12.5;

  /// Notes previews, counts, times, marks. What you glance at.
  ///
  /// Half a point *up* from the 10.5 it replaces: below 11 the fallback faces
  /// on Android stop hinting cleanly, and this is the size the notes preview
  /// under a task title is set in.
  static const fsMeta = 11.0;

  /// Menu and picker items, which are targets before they are text.
  static const fsMenu = 15.0;

  /// The name of the view you are in - Parked, Notes, History, Thoughts, the
  /// list - set large, the way an editorial page heads a section. The one
  /// size above the menus, and only ever used for that: a title that is the
  /// same size as the rows under it is a row.
  static const fsTitle = 24.0;

  /// A name inside a view, as a headline: a shelf, a section of the overdue
  /// list, a project.
  static const fsHead = 17.0;

  /// The timer's time left: a number read from across the room, which is
  /// the whole job of that screen. Only ever that.
  static const fsReadout = 56.0;

  /// Text laid *into* the calendar grid: the hour gutter, a weekday initial, a
  /// day number in a month tile, the label inside a block.
  ///
  /// The one place the scale above cannot reach, and it is geometry that
  /// stops it: every box here is sized by something other than its contents -
  /// a block's height is its *duration*, a day column's width is a seventh of
  /// what is left after the gutter - so the text has to fit what the clock and
  /// the calendar chose. A 15-minute block at the default hour height is 14
  /// pixels tall; [fsMeta] in it is an overflow, which is exactly how this
  /// token came to exist.
  static const fsGrid = 9.5;

  static const wNormal = FontWeight.w400;
  static const wMedium = FontWeight.w500;

  /// **Content** emphasis, never chrome: Markdown's `**bold**` and the
  /// headings inside a note. The rule above is about the widget's own labels
  /// - a heavier weight there was decoration - but a note that says something
  /// is bold has to look bold, and w500 against w400 is not that.
  static const wStrong = FontWeight.w600;

  /// The **most** the whole widget is enlarged by on a phone. Every size in
  /// this app was picked for a 340x480 desktop window; on a phone that layout
  /// is still the right layout, it is just small, and its hit targets are
  /// smaller than a fingertip. See [UiScale] for why this is one number rather
  /// than a second set of paddings and font sizes.
  ///
  /// A *maximum* rather than a fixed factor: zooming by a flat 1.28 on a 375pt
  /// iPhone leaves the layout only 293 points to lay out in, which is narrower
  /// than the window it was designed for, so the controls at the ends of the
  /// bars get squeezed. [UiScale] takes the largest zoom that still leaves
  /// [designWidth] to work with.
  static const mobileScale = 1.28;

  /// The width every size in this app was chosen against - the desktop window.
  static const designWidth = 340.0;

  /// The narrowest box anything here is laid out in: the desktop window's
  /// resize floor. A zoom the person picked may take the layout below
  /// [designWidth] - that is what asking for bigger means - but not below this.
  static const minLayoutWidth = 260.0;

  /// The zoom levels the settings offer, on top of the phone's own enlargement
  /// (see [UiScale]). Steps rather than a slider: "130%" is something you can
  /// pick again on the next device, a slider's 1.2734 is not.
  static const zoomSteps = [0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5];

  /// --hero-dur / --hero-ease. Previously duplicated between CSS and
  /// HERO_MS in main.ts.
  static const heroDur = Duration(milliseconds: 380);
  static const heroEase = Cubic(0.2, 0.9, 0.25, 1);

  /// The slide-out on a checked-off task. Was the 320ms timeout in main.ts,
  /// which had to match the `slide-out` keyframe by hand.
  static const slideOutDur = Duration(milliseconds: 320);

  /// How a panel that covers the content area arrives and leaves - Settings,
  /// the sound sheet, the task composer.
  ///
  /// One pair for all of them, because they are the same gesture: something
  /// slides over what you were doing and slides back off it. Two of them
  /// animating at different speeds is the kind of difference nobody can name
  /// and everybody notices.
  ///
  /// Shorter than [heroDur]: the focus flight is a thing *moving*, and the eye
  /// wants to follow it. A sheet is a thing *appearing*, and waiting for it is
  /// waiting.
  static const sheetDur = Duration(milliseconds: 220);

  /// Decelerating, so the panel arrives rather than stops. Same family as
  /// [heroEase] with less overshoot in the tail - a sheet has an edge that
  /// lines up with the window, and an eased-past-and-back edge reads as slop.
  static const sheetEase = Cubic(0.2, 0.85, 0.3, 1);

  static const nudgeBobDur = Duration(milliseconds: 1150);
  static const nudgeBobDistance = 9.0;

  /// What you read and press: tasks, notes, thoughts, the dock, menus.
  /// Plus Jakarta Sans, bundled (Fontsource's latin statics, so anything
  /// outside Latin-1 falls back to the platform face).
  static const fontFamily = 'Plus Jakarta Sans';
  static const fontFallback = [
    'Segoe UI Variable Text',
    'Segoe UI',
    '.SF UI Text',
    'Roboto',
    'system-ui',
  ];

  /// Numbers, counts, times, ages, small labels - and Markdown being
  /// written. Geist Mono.
  static const fontMono = 'Geist Mono';
  static const fontMonoFallback = ['Cascadia Mono', 'Consolas', 'Menlo'];

  /// A count or a time beside something: mono, quiet.
  static TextStyle number({
    double size = T.fsMeta,
    Color color = T.muted,
    FontWeight weight = T.wNormal,
  }) => TextStyle(
    fontFamily: fontMono,
    fontFamilyFallback: fontMonoFallback,
    fontSize: size,
    color: color,
    fontWeight: weight,
    letterSpacing: 0,
    height: 1.2,
  );

  /// Names and headlines: a view's title, a workspace on home, a shelf's
  /// name. The body face, semibold and tracked tight - no serif (Marco,
  /// 2026-12-11).
  static TextStyle headline({
    double size = T.fsTitle,
    Color color = T.text,
    double height = 1.1,
  }) => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
    fontSize: size,
    color: color,
    fontWeight: T.wStrong,
    height: height,
    letterSpacing: size * -0.025,
  );

  /// The eight workspace colours: one lightness, one chroma, eight hues, so
  /// no workspace is louder than another and none competes with [warn].
  /// Stored as hex; [wsColor] maps any colour picked from an older palette
  /// onto the nearest of these, so nothing migrates.
  static const workspaceColors = [
    Color(0xFF8FA8F0), // blue
    Color(0xFF86CFA4), // mint
    Color(0xFFE3C27C), // sand
    Color(0xFFEE8F84), // coral
    Color(0xFFE79BC6), // rose
    Color(0xFFB4A2F2), // violet
    Color(0xFF78C8DA), // cyan
    Color(0xFFCBC4B6), // stone
  ];

  /// How a stored workspace or calendar colour is drawn: the palette entry
  /// nearest its hue, or stone for a grey. Every palette this app has had
  /// stored its own hexes, so this is what keeps a workspace made in 2026
  /// and one made today looking like one set.
  static Color wsColor(String hex) {
    final c = parseHex(hex);
    if (workspaceColors.contains(c)) return c;
    final hsl = HSLColor.fromColor(c);
    if (hsl.saturation < 0.18) return workspaceColors.last;
    Color best = workspaceColors.first;
    var bestD = 999.0;
    for (final p in workspaceColors.take(workspaceColors.length - 1)) {
      final d = (HSLColor.fromColor(p).hue - hsl.hue).abs();
      final wrap = math.min(d, 360 - d);
      if (wrap < bestD) {
        bestD = wrap;
        best = p;
      }
    }
    return best;
  }

  static Color parseHex(String hex) {
    final s = hex.replaceAll('#', '');
    if (s.length != 6) return accent;
    return Color(int.parse('FF$s', radix: 16));
  }

  static String toHex(Color c) {
    int ch(double v) => (v * 255).round() & 0xff;
    return '#${ch(c.r).toRadixString(16).padLeft(2, '0')}'
        '${ch(c.g).toRadixString(16).padLeft(2, '0')}'
        '${ch(c.b).toRadixString(16).padLeft(2, '0')}';
  }

  /// The window base tinted with a slice of the active workspace colour.
  ///
  /// **6%, down from 16%.** At 16 the tint was the loudest thing in the
  /// window and it was saying the least: the workspace's name is on the bar,
  /// in its own colour, an inch from the tint that was repeating it. Six is
  /// enough that switching workspaces is visibly a change of room and not
  /// enough to sit under a task list all day. The same reasoning the calendar
  /// chrome already used - see [calendarBackground], which mixes 12% because
  /// grey has no hue to carry the signal.
  static Color tintedBackground(Color ws) => Color.lerp(bg, ws, 0.05)!;

  static Color tintedBorder(Color ws) =>
      Color.lerp(const Color(0x14F4F0E7), ws, 0.22)!;

  /// The calendar's own chrome, in place of the workspace tint.
  ///
  /// Every other view is a view of one workspace, and tinting the window with
  /// that workspace's colour is telling you which one you are in. The calendar
  /// is not: it can show every workspace at once, and each block on it is
  /// already drawn in *its own* calendar's colour - which is the whole point of
  /// the week view, and which a window mixed 16% into one of those colours was
  /// quietly working against. So while it owns the window the tint drops out
  /// and this neutral takes its place.
  ///
  /// Two neutrals, decided together though only one is reachable: [calendarInk]
  /// is what mixes in today, [calendarInkLight] is the eggshell the light theme
  /// will take when it exists (still in FEATURES.md's backlog). Pairing them
  /// here rather than leaving the second to be invented later is the point -
  /// "neutral" means something different against a dark window than a pale one,
  /// and deciding it twice is how the two end up unrelated.
  static const calendarInk = Color(0xFF908D84);
  static const calendarInkLight = Color(0xFFF1EBDD);

  /// The same two mixes [tintedBackground] and [tintedBorder] make, with the
  /// neutral in place of the workspace colour. Lighter mixes than those, since
  /// grey has no hue to carry the signal and reads as dirt if it is laid on as
  /// thickly as a colour.
  static const calendarBackground = Color(0xE823221F);

  static final calendarBorder = Color.lerp(
    const Color(0x14FFFFFF),
    calendarInk,
    0.22,
  )!;

  /// The side-thought pile's colour, wherever it is drawn - the bubble, the
  /// capture pane, the footer's meter and the list.
  ///
  /// Side thoughts are global: one pile, every workspace, no `workspace_uuid`.
  /// They used to be drawn in the current workspace's colour anyway, which
  /// told you something untrue - that this pile belonged to this list, and
  /// that switching would show a different one. The app's own accent belongs
  /// to no workspace, which is exactly the claim to make. The alarm the pile
  /// escalates towards is derived from this, so it no longer changes hue as
  /// you move between workspaces either.
  static const thoughts = Color(0xFFB4A2F2);

  /// Text and icons laid on a solid [fill] - a workspace's colour, mostly.
  ///
  /// **A deep shade of the fill's own hue, not black.** Black on a pastel red
  /// is legible and looks wrong: the two have nothing to do with each other,
  /// so the label reads as printed on rather than belonging to the block.
  /// The same hue at a sixth of the lightness keeps black's contrast (about
  /// 5:1 on the pastels) and reads as one object. White was the other way
  /// out and does not work on these colours: on a pastel red it is under 3:1,
  /// and on the mint and the amber it is barely there at all - and darkening
  /// the fills until white works turns the amber brown.
  ///
  /// A dark fill gets the mirror image, a near-white tinted the same way.
  /// Saturation is capped so a vivid fill does not get a neon ink; a grey
  /// fill has none to cap and gets a plain dark grey.
  static Color inkOn(Color fill) {
    final hsl = HSLColor.fromColor(fill);
    if (fill.computeLuminance() > 0.3) {
      return hsl
          .withSaturation(math.min(hsl.saturation, 0.55))
          .withLightness(0.14)
          .toColor();
    }
    return hsl
        .withSaturation(math.min(hsl.saturation, 0.35))
        .withLightness(0.95)
        .toColor();
  }

  /// The side of a raised block: the same hue, darker. Laid along the right
  /// and bottom edges of a calendar event, it is the whole of the 3D - no
  /// blur, no light source, just a face sitting on its own edge, which reads
  /// as "this pops out" at 14px tall where a soft shadow reads as dirt.
  static Color edgeOf(Color fill) {
    // Desaturated as well as darkened: a vivid fill darkened alone gives a
    // neon edge that reads as an outline, not as the block's side.
    final hsl = HSLColor.fromColor(fill);
    return hsl
        .withSaturation(hsl.saturation * 0.6)
        .withLightness(hsl.lightness * 0.55)
        .toColor();
  }

  static ThemeData themeData() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      textTheme: base.textTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        bodyColor: text,
        displayColor: text,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.28),
        selectionHandleColor: accent,
      ),
      colorScheme: base.colorScheme.copyWith(
        primary: accent,
        onPrimary: bgSolid,
        error: danger,
        surface: bgSolid,
      ),
    );
  }
}

/// A global zoom applied to the entire widget.
///
/// The desktop and mobile builds share one set of size tokens. Rather than fork
/// every padding, font size and icon per platform - which would drift the two
/// builds apart one literal at a time - the tree is laid out at 1/[scale] of
/// the real viewport and drawn back up as a whole. Proportions stay identical
/// to the desktop widget by construction, and there is a single number to tune.
///
/// The MediaQuery has to be shrunk alongside the transform, or the subtree
/// lays out for a viewport larger than the one it ends up occupying: the
/// bottom of the list would fall off the screen, and safe-area insets would be
/// over-applied by exactly [scale].
///
/// [zoom] is the person's own setting, multiplied on top. It is allowed to
/// cost the layout its design width - a narrower layout is what "bigger" buys
/// in a window that stays the same size - but never past [T.minLayoutWidth],
/// the narrowest window the app already has to work in.
class UiScale extends StatelessWidget {
  const UiScale({
    super.key,
    required this.scale,
    this.zoom = 1.0,
    required this.child,
  });

  /// The **maximum** automatic zoom. The zoom actually applied is whatever
  /// leaves at least [T.designWidth] to lay out in - see [effectiveScale].
  final double scale;

  /// The setting, 1.0 for none.
  final double zoom;

  final Widget child;

  /// The largest zoom no greater than [max] that still leaves the layout its
  /// design width.
  ///
  /// Never below 1: shrinking the widget to fit a very narrow screen would
  /// make the text smaller than the desktop build, which is the opposite of
  /// what this is for.
  ///
  /// [zoom] multiplies that, capped where the layout would fall below
  /// [T.minLayoutWidth] (and never capped below the automatic zoom, so a
  /// screen narrower than that floor is no worse off than it was).
  @visibleForTesting
  static double effectiveScale(double width, double max, {double zoom = 1.0}) {
    if (width <= 0) return 1.0;
    final auto = max <= 1.0
        ? 1.0
        : (width / T.designWidth).clamp(1.0, max).toDouble();
    final ceiling = width / T.minLayoutWidth;
    final zoomed = auto * zoom;
    return zoomed > ceiling ? (auto > ceiling ? auto : ceiling) : zoomed;
  }

  @override
  Widget build(BuildContext context) {
    if (scale <= 1.0 && zoom == 1.0) return child;

    final mq = MediaQuery.of(context);
    final applied = effectiveScale(mq.size.width, scale, zoom: zoom);
    if (applied == 1.0) return child;
    final size = mq.size / applied;

    return MediaQuery(
      data: mq.copyWith(
        size: size,
        padding: mq.padding / applied,
        viewPadding: mq.viewPadding / applied,
        viewInsets: mq.viewInsets / applied,
      ),
      child: Transform.scale(
        scale: applied,
        alignment: Alignment.topLeft,
        // OverflowBox, not SizedBox. The incoming constraints from MaterialApp
        // are *tight* at the full viewport, and a SizedBox cannot defy a tight
        // constraint - it was silently ignored, the subtree laid out at the
        // full screen width, and Transform then magnified that by [scale], so
        // ~22% of the width and height fell off the screen with no overflow
        // warning (a Transform does not report one). OverflowBox is the widget
        // that actually hands a child different constraints than it was given.
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size.width,
          maxWidth: size.width,
          minHeight: size.height,
          maxHeight: size.height,
          child: child,
        ),
      ),
    );
  }
}

/// Bobbing wrapper for the focus tile. Runs only while [active], so the
/// animation is not burning frames whenever the nudge is switched off.
class NudgeBob extends StatefulWidget {
  const NudgeBob({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<NudgeBob> createState() => _NudgeBobState();
}

class _NudgeBobState extends State<NudgeBob>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: T.nudgeBobDur,
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(NudgeBob oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_c.value);
        return Transform.translate(
          offset: Offset(0, -lerpDouble(0, T.nudgeBobDistance, t)!),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
