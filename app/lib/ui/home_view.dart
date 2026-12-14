// The home screen: every workspace as a big square of its own colour, its
// projects listed inside it. What the app opens on at launch when there is no
// checklist to open - so it does not open on the tasks of a workspace you are
// not working in (Marco, 2026-11-09).
//
// What the app opens on at launch, and since 2026-11-20 a place you can go
// back to: the Home row heading the dock's workspace menu (the overview of
// what that menu lists), or H on a keyboard. Picking a square switches to
// that workspace; picking a project line opens the project. Anything else
// picked in the dock leaves it too (AppState._closeOtherViews clears it).
//
// Flat blocks in the workspace colour with `T.inkOn` text, no border - the
// look the dock's workspace segment already has, at the size of a tile.
//
// Under the squares, the timed notifications still to go off (Marco,
// 2026-12-14): soonest first, a tap edits one, the × deletes it.

import 'package:flutter/material.dart';

import '../sync/models.dart';
import '../theme.dart';
import 'list_rule.dart';
import 'overdue.dart';
import 'overdue_view.dart';

/// How wide a square wants to be before another column is worth adding.
const kHomeTile = 168.0;

/// How many project lines a square draws before "+n more".
const kHomeProjectLines = 3;

class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    required this.workspaces,
    required this.projectsOf,
    required this.openCounts,
    required this.onOpen,
    required this.onOpenProject,
    this.overdueOf,
    this.overdueCounts = const {},
    this.onOpenOverdue,
    this.pings = const [],
    this.onOpenPing,
    this.onDeletePing,
  });

  final List<Workspace> workspaces;

  /// The pings still to go off, each with when it next does
  /// ([AppState.upcomingPings]).
  final List<(Ping, DateTime)> pings;
  final ValueChanged<Ping>? onOpenPing;
  final ValueChanged<Ping>? onDeletePing;

  /// Opens the overdue list (overdue_view.dart). Null draws no strip.
  final VoidCallback? onOpenOverdue;

  /// Overdue in a workspace, its projects included, and per list - see
  /// overdue.dart. Null counts nothing.
  final int Function(String uuid)? overdueOf;
  final Map<String, int> overdueCounts;
  final List<Workspace> Function(String uuid) projectsOf;

  /// Open tasks per workspace and project uuid.
  final Map<String, int> openCounts;

  final ValueChanged<Workspace> onOpen;
  final ValueChanged<Workspace> onOpenProject;

  /// Columns for [width]: at least two, so a phone gets squares and not a
  /// stack of banners.
  static int columnsFor(double width) =>
      (width / kHomeTile).floor().clamp(2, 6);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 6 * kHomeTile + 2 * T.s3),
        child: LayoutBuilder(
          builder: (context, box) {
            final columns = columnsFor(box.maxWidth - 2 * T.s3);
            final grid = CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    T.s3,
                    onOpenOverdue == null ? T.s3 : T.s2,
                    T.s3,
                    T.s4,
                  ),
                  sliver: SliverGrid.count(
                    crossAxisCount: columns,
                    mainAxisSpacing: T.s2,
                    crossAxisSpacing: T.s2,
                    children: [
                      for (final w in workspaces)
                        _Square(
                          workspace: w,
                          projects: projectsOf(w.uuid),
                          openCounts: openCounts,
                          overdue: overdueOf?.call(w.uuid) ?? 0,
                          overdueCounts: overdueCounts,
                          onOpen: () => onOpen(w),
                          onOpenProject: onOpenProject,
                        ),
                    ],
                  ),
                ),
                if (pings.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(T.s3, 0, T.s3, T.s4),
                    sliver: SliverToBoxAdapter(
                      child: _Pings(
                        pings: pings,
                        onOpen: onOpenPing,
                        onDelete: onDeletePing,
                      ),
                    ),
                  ),
              ],
            );
            final open = onOpenOverdue;
            if (open == null) return grid;
            // Every overdue task in one list, above the squares that count
            // them per workspace.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(T.s3, T.s3, T.s3, 0),
                  child: OverdueStrip(
                    count: overdueCounts.values.fold(0, (n, c) => n + c),
                    onOpen: open,
                  ),
                ),
                Expanded(child: grid),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Square extends StatefulWidget {
  const _Square({
    required this.workspace,
    required this.projects,
    required this.openCounts,
    required this.onOpen,
    required this.onOpenProject,
    this.overdue = 0,
    this.overdueCounts = const {},
  });

  final int overdue;
  final Map<String, int> overdueCounts;

  final Workspace workspace;
  final List<Workspace> projects;
  final Map<String, int> openCounts;
  final VoidCallback onOpen;
  final ValueChanged<Workspace> onOpenProject;

  @override
  State<_Square> createState() => _SquareState();
}

class _SquareState extends State<_Square> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final w = widget.workspace;
    final base = T.wsColor(w.color);
    // A deep tone of the workspace, its name in the colour itself: the
    // squares say which is which without being the loudest thing on the
    // screen - that is the overdue mark's job.
    final fill = Color.lerp(T.bgSolid, base, _hovered ? 0.2 : 0.13)!;
    const ink = T.text;
    final open = widget.openCounts[w.uuid] ?? 0;
    final shown = widget.projects.take(kHomeProjectLines).toList();
    final more = widget.projects.length - shown.length;

    return Semantics(
      button: true,
      label: '${w.name}, $open open',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onOpen,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(T.radius),
            ),
            padding: const EdgeInsets.fromLTRB(T.s3, T.s3, T.s2, T.s2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: T.s1),
                  child: Text(
                    w.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: T.headline(color: base),
                  ),
                ),
                const SizedBox(height: 2),
                const SizedBox(height: T.s1),
                if (open > 0) Text('$open open', style: T.number()),
                if (widget.overdue > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: OverdueMark(
                      count: widget.overdue,
                      label: true,
                      ink: T.warn,
                    ),
                  ),
                const Spacer(),
                // Clipped rather than overflowing: a small square with three
                // projects keeps its name and loses lines from the bottom.
                ClipRect(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final p in shown)
                        _ProjectLine(
                          name: p.name,
                          open: widget.openCounts[p.uuid] ?? 0,
                          overdue: widget.overdueCounts[p.uuid] ?? 0,
                          ink: ink,
                          onTap: () => widget.onOpenProject(p),
                        ),
                      if (more > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, left: T.s1),
                          child: Text('+$more more', style: T.number()),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectLine extends StatelessWidget {
  const _ProjectLine({
    required this.name,
    required this.open,
    required this.ink,
    required this.onTap,
    this.overdue = 0,
  });

  final String name;
  final int open;
  final int overdue;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Project $name, $open open',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(T.radius / 2),
        hoverColor: ink.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: T.s1, vertical: 3),
          child: Row(
            children: [
              Icon(
                Icons.subdirectory_arrow_right_rounded,
                size: 12,
                color: T.muted,
              ),
              const SizedBox(width: T.s1),
              if (overdue > 0) ...[
                OverdueMark(count: overdue),
                const SizedBox(width: T.s1),
              ],
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: T.fsLabel, color: ink),
                ),
              ),
              if (open > 0) Text('$open', style: T.number()),
            ],
          ),
        ),
      ),
    );
  }
}

/// The timed notifications still to go off, as one card.
class _Pings extends StatelessWidget {
  const _Pings({required this.pings, this.onOpen, this.onDelete});

  final List<(Ping, DateTime)> pings;
  final ValueChanged<Ping>? onOpen;
  final ValueChanged<Ping>? onDelete;

  /// "Today 21:00", "Tomorrow 09:00", "Mon 16 Dec 09:00".
  static String when(DateTime at, [DateTime? now]) {
    final n = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final time = '${two(at.hour)}:${two(at.minute)}';
    final days = DateTime(
      at.year,
      at.month,
      at.day,
    ).difference(DateTime(n.year, n.month, n.day)).inDays;
    if (days == 0) return 'Today $time';
    if (days == 1) return 'Tomorrow $time';
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${wd[at.weekday - 1]} ${at.day} ${mo[at.month - 1]} $time';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(T.s1, 0, T.s1, T.s2),
          child: Text(
            'NOTIFICATIONS',
            style: T.number(size: T.fsMeta, color: T.muted),
          ),
        ),
        for (final (i, (p, at)) in pings.indexed)
          CardSlice(
            first: i == 0,
            last: i == pings.length - 1,
            gap: 0,
            child: InkWell(
              onTap: onOpen == null ? null : () => onOpen!(p),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(T.s3, T.s2, T.s1, T.s2),
                child: Row(
                  children: [
                    Icon(
                      p.repeats
                          ? Icons.repeat_rounded
                          : Icons.notifications_none_rounded,
                      size: 15,
                      color: T.muted,
                    ),
                    const SizedBox(width: T.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.text.isEmpty ? 'Reminder' : p.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: T.fsBody,
                              color: T.text,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              when(at),
                              if (p.repeats) Recur.label(p.recur!),
                            ].join(' · '),
                            style: T.number(),
                          ),
                        ],
                      ),
                    ),
                    if (onDelete != null)
                      Tooltip(
                        message: 'Delete',
                        child: InkWell(
                          onTap: () => onDelete!(p),
                          borderRadius: BorderRadius.circular(T.radius),
                          child: const SizedBox(
                            width: 36,
                            height: 36,
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: T.muted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
