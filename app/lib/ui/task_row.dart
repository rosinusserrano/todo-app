// A single task row, ported from .task in styles.css.
//
// The row animates its own removal. Checking the box does not immediately drop
// the row: it plays the slide-out first, then tells the app to persist and
// reload. That ordering is what made the original feel deliberate rather than
// twitchy, and keeping the animation inside the row means the duration lives in
// one place instead of being mirrored between CSS and a setTimeout.
//
// **The row is a tick box, a title and its marks, and nothing else.** The
// actions are not here at all any more - they live in an overlay bar
// (task_actions.dart), asked for by the one gesture each pointer has spare:
// right-click with a mouse, a short tap on the text with a finger. What that
// bought, at both sizes:
//
//   - The nine hover icons were invisible at rest but **still in the layout**,
//     which was the right call while they were on the row (revealing an icon
//     must not reflow the text) and the wrong shape overall: in a narrow
//     window most of a row's width belonged to controls that were not on
//     screen, and the title got the remainder.
//   - The touch bar was a second line under every row - on the screen with the
//     least height of any - and wrapped to a third on a task that carried
//     everything.
//
// What is left inline is **state, not actions**: an armed bell, a paperclip, a
// planned-into mark, the flagged task's red bar. Those say what the task is
// carrying and are not pressable; pressing anything means opening the bar.
//
// The two pointers therefore differ only in which gesture opens what:
//
//   | | mouse | finger |
//   | tap / left-click on the text | expand the row in place | open the actions |
//   | double-click on the text | edit it | - |
//   | right-click | open the actions | - |
//   | long press | - | pick the row up to reorder it (the list's) |
//   | swipe left / right | - | delete it / park it (the list's, [swipeable]) |
//
// **The double-click is hand-rolled, and that is the point.** Registering
// Flutter's own `onDoubleTap` beside a tap puts both recognisers in one arena,
// and the tap then cannot fire until the double-tap window has expired - which
// buys a second way into the composer at the price of 300ms of lag on *every*
// expansion, the commonest click there is. So the first click expands
// immediately and arms a timer; a second click while that timer is live undoes
// the expansion and opens the composer instead. A double-click is one gesture,
// not a click plus an edit, so the row is left exactly as it was found.
//
// **Selecting several** is Ctrl+click with a mouse and *Select* in the bar
// with a finger. Once anything is selected a plain click or tap on a row toggles
// it too, because a selection you have to hold a modifier to extend is one that
// ends the moment your hand moves. What a selection is *for* lives in the shell.
//
// Editing is the pencil inside that bar on both, and expanding is an action in
// it on both - a phone has no left-click to spare and a mouse has no reason to
// give up a cheap way into the read view. The double-click is a *shortcut* to
// that pencil, not a replacement for it: it is the one thing on this row a
// finger cannot do, so the bar stays the way both pointers can always get
// there.
//
// **The swipes are shortcuts too** (Marco, 2026-11-24): left past the
// threshold deletes, right parks (the move picker opens, the row springs
// back). Hand-rolled rather than `Dismissible`, for the delete's sake:
// `Dismissible` wants the row gone from the tree the moment `onDismissed`
// returns, and the list only loses it after an awaited write and reload - a
// rebuild in between is an assertion. Here the row flies off, collapses with
// the same [_leave] a tick uses, and stays in the tree at zero height until
// the list drops it. Touch only, and only where the shell says so: the row's
// horizontal drag is deeper than the view swipe and the planning `Draggable`,
// so it would win both arenas - which is right for the view swipe on a row
// (the space under the list still turns the page) and wrong for the drag
// onto a calendar block, which is why the shell turns it off there.

import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../layout.dart';
import '../sync/models.dart';
import '../link_titles.dart';
import '../theme.dart';
import 'list_rule.dart';
import 'markdown_text.dart';
import 'overdue.dart';
import 'reminder_menu.dart';
import 'task_actions.dart';
import 'task_detail.dart';

class TaskRow extends StatefulWidget {
  const TaskRow({
    super.key,
    required this.task,
    required this.accent,
    required this.onComplete,
    required this.onDelete,
    required this.onFocus,
    this.onSetReminder,
    this.onPark,
    this.onMakeProject,
    this.onCopyToList,
    this.onUnplan,
    this.onOpenAttachments,
    this.onSetPriority,
    this.onOpen,
    this.onExpand,
    this.attachmentCount = 0,
    this.dragHandle,
    this.divider = true,
    this.selected = false,
    this.selecting = false,
    this.onToggleSelect,
    this.swipeable = false,
    this.stale = false,
  });

  /// Past its workspace's automatic overdue ([Task.isStale]): the row's
  /// fill blinks warn and it says how old it is, until it is done, parked,
  /// given a reminder or deleted. Louder than a due reminder on purpose -
  /// it is meant to be an annoyance worth getting rid of (Marco,
  /// 2026-11-26).
  final bool stale;

  /// Swipe left to delete, right to park ([onPark]). Touch only; the shell
  /// passes false where a horizontal drag already means something on the row.
  final bool swipeable;

  /// This row is in the multi-selection.
  final bool selected;

  /// *Something* is selected, so a plain click extends the selection rather
  /// than doing what a click normally does.
  final bool selecting;

  /// Null where selecting is not offered (the session view).
  final VoidCallback? onToggleSelect;

  final Task task;
  final Color accent;
  final Future<void> Function() onComplete;
  final Future<void> Function() onDelete;
  final VoidCallback onFocus;

  /// Null on the history list, where arming a reminder makes no sense.
  final Future<void> Function(DateTime?)? onSetReminder;

  /// Shelve this task in a parked group. Takes the anchor of the row that
  /// opened it so the picker lands under the task rather than at the pointer.
  final Future<void> Function(RelativeRect anchor)? onPark;

  /// Turn the task into a project of its name, in its place on the list. Null
  /// inside a project (one level only) and wherever the row is not on a list.
  final Future<void> Function()? onMakeProject;

  /// Put the title on the open checklist, leaving the task where it is. Null
  /// while no checklist is open, which is what hides it.
  final Future<void> Function()? onCopyToList;

  /// Take this task back out of the calendar block it is planned into. Offered
  /// only on a task that *is* planned, which is also the only case where the
  /// row draws the mark saying so.
  final Future<void> Function()? onUnplan;

  /// Opens the attachment list. Null on history, where attaching a document to
  /// something already finished is not a thing worth offering.
  final VoidCallback? onOpenAttachments;

  /// Flag or unflag. Null on history, where "urgent" no longer means anything.
  final Future<void> Function(bool high)? onSetPriority;

  /// Open the task's long form - the composer, with its fields. Reached from
  /// the pencil in the action bar; the row's own text is the *read* view now.
  final VoidCallback? onOpen;

  /// Show the task's read-only long form somewhere the row cannot reach.
  ///
  /// Non-null only where the **shell** owns that view: on a phone the expanded
  /// task takes the whole content area, which a row inside a scrolling list
  /// cannot do for itself. Null means the row expands in place, which is what
  /// a pointer gets - the tasks above and below stay where they were and the
  /// list scrolls past them.
  final VoidCallback? onExpand;

  /// Drives the paperclip mark. A task carrying documents says so without being
  /// asked - it is state, not an action offered on demand.
  final int attachmentCount;

  /// The reorder grip, on the **right**. It was on the left, where it sat
  /// between the edge of the row and the tick box and pushed both the title and
  /// the notes in by its own width on every row in the list. Nothing else is
  /// over there any more, and a grip is the one control that does not need to
  /// be near the text it moves.
  ///
  /// Null on touch, where a long press anywhere on the row picks it up and a
  /// permanent six-dot glyph would be a mark for a gesture that does not need
  /// one.
  final Widget? dragHandle;

  /// A [ListRule] under the row. The list turns it off for its last row, so
  /// the bars separate items rather than underline them.
  final bool divider;

  @override
  State<TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<TaskRow> with TickerProviderStateMixin {
  late final AnimationController _out = AnimationController(
    vsync: this,
    duration: T.slideOutDur,
  );
  bool _hovered = false;

  /// How far a swipe has carried the row, in pixels; negative is left. A
  /// controller rather than a field so letting go can animate it home (or off
  /// the edge) with the same value the finger was writing.
  late final AnimationController _swipe = AnimationController.unbounded(
    vsync: this,
  )..addListener(_swipeMoved);

  /// Past the threshold on the current side - kept so the haptic tick fires
  /// once on crossing it, not on every frame beyond it.
  bool _swipeArmed = false;

  /// Showing its details in place. Deliberately per-row state rather than
  /// something the list owns: several open at once is a normal way to read a
  /// checklist, and nothing outside the row needs to know.
  bool _expanded = false;

  /// The row's own box - what the action bar, the reminder menu and the park
  /// picker are anchored to now that none of them has an icon to hang off.
  final _rowKey = GlobalKey();

  /// The stale blink; only exists while [TaskRow.stale], so a list of fresh
  /// rows runs no tickers.
  AnimationController? _blink;

  void _syncBlink() {
    final want = widget.stale && !widget.selected;
    if (want && _blink == null) {
      _blink = AnimationController(vsync: this, duration: kOverdueBlink ~/ 2)
        ..repeat(reverse: true);
    } else if (!want && _blink != null) {
      _blink!.dispose();
      _blink = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _syncBlink();
  }

  @override
  void didUpdateWidget(TaskRow old) {
    super.didUpdateWidget(old);
    _syncBlink();
  }

  /// Live between the two halves of a double-click. A click arriving while it
  /// is still running is the second half; it clears itself after
  /// [kDoubleTapTimeout], which is what makes two deliberate clicks a minute
  /// apart two separate clicks.
  Timer? _secondClick;

  @override
  void dispose() {
    _secondClick?.cancel();
    _blink?.dispose();
    _swipe.dispose();
    _out.dispose();
    super.dispose();
  }

  /// Play the slide-out, then hand off. Awaiting the animation before the
  /// callback means the row is visually gone by the time the list rebuilds,
  /// so it never flickers back in for a frame.
  Future<void> _leave(Future<void> Function() action) async {
    await _out.forward();
    if (!mounted) return;
    await action();
  }

  // ---------------------------------------------------------------- swipe

  bool get _swipes =>
      widget.swipeable && !widget.selecting && Layout.of(context).touch;

  /// How far a swipe has to travel to count: a third of the row, but never so
  /// little on a narrow one that scrolling at a slant deletes.
  double _swipeThreshold(double width) => (width * 0.35).clamp(72.0, 160.0);

  void _swipeMoved() {
    final width = context.size?.width ?? 0;
    final armed = _swipe.value.abs() >= _swipeThreshold(width);
    if (armed != _swipeArmed) {
      _swipeArmed = armed;
      if (armed) HapticFeedback.selectionClick();
    }
  }

  void _swipeUpdate(DragUpdateDetails d) {
    var dx = _swipe.value + d.delta.dx;
    // Nothing to reveal on a side with no action: the row stays put.
    if (dx > 0 && widget.onPark == null) dx = 0;
    _swipe.value = dx;
  }

  Future<void> _swipeEnd(DragEndDetails d) async {
    final width = context.size?.width ?? 0;
    final dx = _swipe.value;
    final v = d.primaryVelocity ?? 0;
    // Far enough, or flung that way from a deliberate start.
    final go =
        dx.abs() >= _swipeThreshold(width) ||
        (dx.abs() > 24 && v.abs() > 900 && v.sign == dx.sign);
    if (!go || dx == 0) {
      await _swipeHome();
      return;
    }
    if (dx < 0) {
      await _swipe.animateTo(
        -width,
        duration: T.slideOutDur,
        curve: Curves.easeOut,
      );
      if (!mounted) return;
      await _leave(widget.onDelete);
      return;
    }
    // Park: the row springs back while the picker opens over it. If something
    // is chosen the list drops the row; if not, it was never anywhere else.
    unawaited(_swipeHome());
    await _openParkMenu();
  }

  Future<void> _swipeHome() => _swipe.animateTo(
    0,
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOutCubic,
  );

  /// What a swipe uncovers: the action on the side it is moving away from,
  /// faint until the threshold and solid past it.
  Widget _swipeBackground(double dx, double width) {
    final delete = dx < 0;
    final fill = delete ? T.danger : widget.accent;
    final armed = dx.abs() >= _swipeThreshold(width);
    final ink = armed ? T.inkOn(fill) : fill;
    return Container(
      color: fill.withValues(alpha: armed ? 1 : 0.22),
      alignment: delete ? Alignment.centerRight : Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: T.s4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            delete ? Icons.delete_outline_rounded : Icons.inbox_rounded,
            size: 18,
            color: ink,
          ),
          const SizedBox(width: T.s2),
          Text(
            delete ? 'Delete' : 'Park',
            style: TextStyle(
              fontSize: T.fsLabel,
              fontWeight: T.wMedium,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }

  /// Where a menu opened from the row should appear.
  RelativeRect? _menuAnchor() {
    final rect = taskActionAnchor(context, key: _rowKey);
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (rect == null || overlay == null) return null;

    return RelativeRect.fromLTRB(
      rect.left,
      rect.bottom,
      overlay.size.width - rect.left,
      0,
    );
  }

  Future<void> _openReminderMenu() async {
    final onSet = widget.onSetReminder;
    final at = _menuAnchor();
    if (onSet == null || at == null) return;

    await showReminderMenu(
      context: context,
      position: at,
      armed: widget.task.remindAtTime,
      onChosen: onSet,
    );
  }

  Future<void> _openParkMenu() async {
    final onPark = widget.onPark;
    final at = _menuAnchor();
    if (onPark == null || at == null) return;
    await onPark(at);
  }

  /// A click that belongs to the selection rather than to the row: Ctrl held,
  /// or a selection already under way. Returns whether it was taken.
  bool _selectInstead() {
    final toggle = widget.onToggleSelect;
    if (toggle == null) return false;
    if (!widget.selecting && !HardwareKeyboard.instance.isControlPressed) {
      return false;
    }
    toggle();
    return true;
  }

  /// Read the task. In place under a pointer, whole-screen where the shell has
  /// said it will take it ([TaskRow.onExpand]).
  void _toggleExpanded() {
    final elsewhere = widget.onExpand;
    if (elsewhere != null) {
      elsewhere();
      return;
    }
    setState(() => _expanded = !_expanded);
  }

  /// A left-click on the text, under a pointer.
  ///
  /// The first one expands the row and arms [_secondClick]; one that arrives
  /// while that is live is a double-click, which puts the expansion back and
  /// opens the composer. See the note in the file header for why this is not
  /// `GestureDetector.onDoubleTap`.
  void _clickText() {
    final open = widget.onOpen;

    if (_secondClick != null && open != null) {
      _secondClick!.cancel();
      _secondClick = null;
      // Undo the first click of the pair - but only the in-place expansion.
      // Where the shell takes the read view ([TaskRow.onExpand]) there is
      // nothing to put back, and calling it again would open it twice.
      if (widget.onExpand == null) setState(() => _expanded = !_expanded);
      open();
      return;
    }

    _toggleExpanded();
    _secondClick?.cancel();
    _secondClick = Timer(kDoubleTapTimeout, () => _secondClick = null);
  }

  /// What the bar offers for this row. An action whose callback is null is not
  /// in the list at all, which is how the session view's rows come out with
  /// four buttons and the task list's with nine.
  List<TaskActionItem> _actions() {
    final task = widget.task;
    final armed = task.remindAtTime;
    final due = task.isDue();
    final high = task.isHighPriority;

    return [
      // The order the old bar had, and it is the order they are reached for:
      // the two that change what the task *is*, then its documents, then the
      // ones that move it somewhere, then reading and writing it, then the
      // destructive one last.
      if (widget.onSetReminder != null)
        TaskActionItem(
          action: TaskAction.remind,
          icon: armed == null
              ? Icons.notifications_none_rounded
              : Icons.notifications_active_rounded,
          label: armed == null
              ? 'Remind me'
              : 'Reminder ${describeReminder(armed)}',
          color: due ? T.warn : (armed != null ? widget.accent : T.muted),
        ),
      if (widget.onSetPriority != null)
        TaskActionItem(
          action: TaskAction.priority,
          icon: high ? Icons.flag_rounded : Icons.outlined_flag_rounded,
          label: high ? 'Clear high priority' : 'Flag as high priority',
          color: high ? T.flagged : T.muted,
        ),
      if (widget.onOpenAttachments != null)
        TaskActionItem(
          action: TaskAction.attach,
          icon: Icons.attach_file_rounded,
          label: widget.attachmentCount == 0
              ? 'Attach a document'
              : '${widget.attachmentCount} attached',
          color: widget.attachmentCount > 0 ? widget.accent : T.muted,
        ),
      if (widget.onUnplan != null && task.isPlanned)
        TaskActionItem(
          action: TaskAction.unplan,
          icon: Icons.event_busy_rounded,
          label: 'Take it out of its calendar block',
          color: widget.accent,
        ),
      if (widget.onPark != null)
        const TaskActionItem(
          action: TaskAction.park,
          icon: Icons.inbox_rounded,
          label: 'Park it in a group — off the list, not gone',
        ),
      if (widget.onMakeProject != null)
        const TaskActionItem(
          action: TaskAction.project,
          icon: Icons.folder_outlined,
          label: 'Make it a project — a list of its own',
        ),
      if (widget.onCopyToList != null)
        const TaskActionItem(
          action: TaskAction.copyToList,
          icon: Icons.playlist_add_rounded,
          label: 'Copy to the checklist',
        ),
      TaskActionItem(
        action: TaskAction.focus,
        icon: Icons.play_arrow_rounded,
        label: 'Work on this — hides everything else',
        color: task.inProgress ? widget.accent : T.muted,
      ),
      TaskActionItem(
        action: TaskAction.expand,
        icon: _expanded
            ? Icons.close_fullscreen_rounded
            : Icons.open_in_full_rounded,
        label: _expanded ? 'Collapse' : 'Expand — notes and details',
      ),
      if (widget.onOpen != null)
        const TaskActionItem(
          action: TaskAction.edit,
          icon: Icons.edit_outlined,
          label: 'Edit task and notes',
        ),
      if (widget.onToggleSelect != null)
        TaskActionItem(
          action: TaskAction.select,
          icon: widget.selected
              ? Icons.check_box_rounded
              : Icons.check_box_outline_blank_rounded,
          label: widget.selected
              ? 'Unselect'
              : 'Select - then pick others to move them together (Ctrl+click)',
          color: widget.selected ? widget.accent : T.muted,
        ),
      const TaskActionItem(
        action: TaskAction.delete,
        icon: Icons.close_rounded,
        label: "Delete (don't log)",
        color: T.danger,
      ),
    ];
  }

  /// Open the bar, then run whatever was pressed.
  ///
  /// The bar itself knows nothing about tasks - it resolves to an enum and the
  /// row is what turns that back into a callback, which is what keeps a park
  /// picker and a reminder menu (both of which want an anchor of their own)
  /// out of it.
  Future<void> _openActions({Offset? at}) async {
    final layout = Layout.of(context);
    final anchor = taskActionAnchor(context, key: _rowKey, at: at);
    if (anchor == null) return;

    final chosen = await showTaskActions(
      context,
      anchor: anchor,
      items: _actions(),
      layout: layout,
    );
    if (chosen == null || !mounted) return;

    switch (chosen) {
      case TaskAction.remind:
        await _openReminderMenu();
      case TaskAction.priority:
        await widget.onSetPriority?.call(!widget.task.isHighPriority);
      case TaskAction.attach:
        widget.onOpenAttachments?.call();
      case TaskAction.unplan:
        await widget.onUnplan?.call();
      case TaskAction.park:
        await _openParkMenu();
      case TaskAction.project:
        await widget.onMakeProject?.call();
      case TaskAction.copyToList:
        await widget.onCopyToList?.call();
      case TaskAction.focus:
        widget.onFocus();
      case TaskAction.expand:
        _toggleExpanded();
      case TaskAction.edit:
        widget.onOpen?.call();
      case TaskAction.select:
        widget.onToggleSelect?.call();
      case TaskAction.delete:
        await _leave(widget.onDelete);
    }
  }

  @override
  Widget build(BuildContext context) {
    final due = widget.task.isDue();
    final armed = widget.task.remindAtTime;
    final high = widget.task.isHighPriority;
    final layout = Layout.of(context);
    final touch = layout.touch;

    return AnimatedBuilder(
      animation: _out,
      builder: (context, child) {
        final t = Curves.easeIn.transform(_out.value);
        return Opacity(
          // Fully transparent at the end, matching the slide-out keyframe.
          opacity: 1 - t,
          child: Transform.translate(
            offset: Offset(40 * t, 0),
            child: Align(
              heightFactor: 1 - t,
              alignment: Alignment.topCenter,
              child: child,
            ),
          ),
        );
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          // Anywhere on the row, not only on the text: a right-click is aimed
          // at the row, and the text is a fraction of it on a short title.
          // Opaque so the blank space to the right of a title is part of the
          // target rather than a hole in it.
          behavior: HitTestBehavior.opaque,
          // Only while it means something: an onTap here would otherwise sit
          // in the arena against the text's own tap on every click.
          onTap: widget.onToggleSelect != null && (widget.selecting || !touch)
              ? _selectInstead
              : null,
          onSecondaryTapUp: touch
              ? null
              : (d) => _openActions(at: d.globalPosition),
          onHorizontalDragUpdate: _swipes ? _swipeUpdate : null,
          onHorizontalDragEnd: _swipes ? _swipeEnd : null,
          onHorizontalDragCancel: _swipes ? _swipeHome : null,
          child: _swipeable(Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _staleFill(due: due, Container(
                key: _rowKey,
                // No gap between rows and no box around one: the rule below says
                // where a row ends (see list_rule.dart). Taller padding instead, so
                // a row is still a finger's height.
                padding: const EdgeInsets.symmetric(
                  horizontal: T.s2,
                  vertical: T.s2 + 2,
                ),
                decoration: BoxDecoration(
                  // A due reminder outranks focus for the row's colour: focus is a
                  // state you chose and can see, an overdue reminder is the thing
                  // asking for attention.
                  // Selected outranks everything: it is the state you are about to
                  // act on, and a row that is both overdue and selected has to be
                  // unmistakably part of the batch.
                  // A stale row's fill is _staleFill's, under this one.
                  color: widget.selected
                      ? widget.accent.withValues(alpha: 0.24)
                      : _blink != null
                      ? null
                      : due
                      ? T.warn.withValues(alpha: 0.07)
                      : widget.task.inProgress
                      ? widget.accent.withValues(alpha: 0.16)
                      : high
                      ? T.flagged.withValues(alpha: 0.09)
                      // At rest a row has no fill at all - only a state
                      // is coloured, so a colour always means something.
                      : (_hovered ? T.surface : null),
                  // No border on any state: the fill alone says it, and a row
                  // that is a block of colour reads as one thing where a ruled
                  // box reads as a form field.
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        // The invariant mark of a flagged task: a bar down the
                        // leading edge, which is the one channel neither the
                        // overdue nor the focus state uses. A row can therefore say
                        // "urgent, overdue and being worked on" without any of the
                        // three overwriting another.
                        if (high) ...[
                          Container(
                            width: 3,
                            height: 17,
                            decoration: BoxDecoration(
                              color: T.flagged,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: T.s1),
                        ],
                        _Checkbox(
                          accent: widget.accent,
                          onChanged: () => _leave(widget.onComplete),
                        ),
                        const SizedBox(width: T.s2),
                        Expanded(
                          child: _TaskText(
                            task: widget.task,
                            // The preview is what the expansion replaces, so it
                            // only earns its line while the row is closed.
                            showPreview: !_expanded,
                            // A finger asks for the actions, a mouse reads the
                            // task - see the table in the file header.
                            onTap: () {
                              if (_selectInstead()) return;
                              touch ? _openActions() : _clickText();
                            },
                          ),
                        ),
                        _StateMarks(
                          accent: widget.accent,
                          size: touch ? 15 : 13,
                          due: due,
                          armed: armed != null,
                          attached: widget.attachmentCount > 0,
                          planned: widget.task.isPlanned,
                          voice: widget.task.audio != null,
                          staleAge: widget.stale
                              ? describeAge(widget.task.createdAtTime)
                              : null,
                        ),
                        if (widget.dragHandle != null) widget.dragHandle!,
                      ],
                    ),

                    // The read view, in place. Only ever reached under a pointer:
                    // on touch [TaskRow.onExpand] hands this to the shell, which
                    // gives it the screen.
                    if (_expanded)
                      Padding(
                        padding: EdgeInsets.only(
                          left: _textInset(high),
                          right: T.s1,
                          top: T.s2,
                          bottom: T.s1 / 2,
                        ),
                        child: TaskDetail(
                          task: widget.task,
                          accent: widget.accent,
                          attachmentCount: widget.attachmentCount,
                        ),
                      ),
                  ],
                ),
              )),
              if (widget.divider) const ListRule(),
            ],
          )),
        ),
      ),
    );
  }

  /// The blinking warn fill under a stale row. Always the same widget, so a
  /// row turning stale (or being selected) never changes the tree's shape.
  ///
  /// Overdue and stale both put a [T.warn] edge down the row's leading side;
  /// a stale one blinks it. The fill stays faint: a list where most rows are
  /// overdue was one vermilion slab, which said nothing about any of them.
  Widget _staleFill(Widget row, {required bool due}) => AnimatedBuilder(
    animation: _blink ?? kAlwaysDismissedAnimation,
    child: row,
    builder: (context, child) {
      final b = _blink;
      final t = b == null ? 1.0 : Curves.easeInOut.transform(b.value);
      final on = b != null || (due && !widget.selected);
      return Stack(
        children: [
          b == null
              ? child!
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: T.warn.withValues(alpha: 0.05 * t),
                  ),
                  child: child,
                ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: IgnorePointer(
              child: ColoredBox(
                color: on
                    ? T.warn.withValues(alpha: 0.25 + 0.75 * t)
                    : const Color(0x00000000),
              ),
            ),
          ),
        ],
      );
    },
  );

  /// The row over what a swipe uncovers. Built whether or not the row swipes,
  /// so starting one never changes the tree's shape under the finger.
  Widget _swipeable(Widget row) => AnimatedBuilder(
    animation: _swipe,
    child: row,
    builder: (context, child) {
      final dx = _swipe.value;
      return ClipRect(
        child: Stack(
          children: [
            Positioned.fill(
              child: dx == 0
                  ? const SizedBox.shrink()
                  : LayoutBuilder(
                      builder: (context, box) =>
                          _swipeBackground(dx, box.maxWidth),
                    ),
            ),
            Transform.translate(offset: Offset(dx, 0), child: child),
          ],
        ),
      );
    },
  );

  /// Where the title starts, so the expanded detail lines up under it rather
  /// than under the tick box.
  double _textInset(bool high) {
    var inset = 18.0 + T.s2; // the checkbox and its gap
    if (high) inset += 3 + T.s1; // the priority bar and its gap
    return inset;
  }
}

/// What the task is carrying, drawn small and **not pressable**.
///
/// These were actions once - the bell, the paperclip and the planned mark were
/// all lit-up buttons that stayed visible without a hover because they were
/// state as much as controls. With the actions gone into the bar, only the
/// state half is left: it answers "does this have a reminder / documents / a
/// slot" at a glance, and pressing anything on the row opens the bar, which is
/// where the matching action is.
class _StateMarks extends StatelessWidget {
  const _StateMarks({
    required this.accent,
    required this.size,
    required this.due,
    required this.armed,
    required this.attached,
    required this.planned,
    this.staleAge,
    this.voice = false,
  });

  final Color accent;
  final double size;
  final bool due;
  final bool armed;
  final bool attached;
  final bool planned;

  /// It has a voice note, which the read view plays.
  final bool voice;

  /// How long a stale task has been on the list ("3w"); null when it is not
  /// stale.
  final String? staleAge;

  @override
  Widget build(BuildContext context) {
    final marks = <Widget>[
      if (staleAge != null)
        Tooltip(
          message: 'On the list for $staleAge - finish it, park it, or give '
              'it a reminder',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.hourglass_bottom_rounded, size: size, color: T.warn),
              Text(
                staleAge!,
                style: const TextStyle(
                  fontSize: T.fsMeta,
                  fontFamily: T.fontMono,
                  color: T.warn,
                ),
              ),
            ],
          ),
        ),
      if (armed)
        Icon(
          due
              ? Icons.notification_important_rounded
              : Icons.notifications_active_rounded,
          size: size,
          color: due ? T.warn : accent,
        ),
      if (attached) Icon(Icons.attach_file_rounded, size: size, color: accent),
      if (voice) Icon(Icons.mic_none_rounded, size: size, color: accent),
      if (planned)
        Icon(Icons.event_available_rounded, size: size, color: accent),
    ];
    if (marks.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(left: T.s1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in marks)
            Padding(
              padding: const EdgeInsets.only(left: T.s1 / 2),
              child: m,
            ),
        ],
      ),
    );
  }
}

/// The title, and the first line of its notes when it has any.
///
/// The preview is how notes stay *readable* without opening anything: it costs
/// no horizontal space, and it answers the question an icon would only have
/// offered to answer. Tapping it does whatever this pointer's tap does - see
/// the table in the file header.
class _TaskText extends StatelessWidget {
  const _TaskText({
    required this.task,
    required this.onTap,
    this.showPreview = true,
  });

  final Task task;
  final VoidCallback? onTap;

  /// False while the row is expanded, where the full notes are directly below
  /// and a one-line preview of them would be the same sentence twice.
  final bool showPreview;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // A URL in the title is drawn as its page's title (link_titles.dart).
        LinkedText(
          task.text,
          style: const TextStyle(
            fontSize: T.fsBody,
            color: T.text,
            height: 1.4,
          ),
        ),
        if (task.hasNotes && showPreview)
          Padding(
            padding: const EdgeInsets.only(top: T.s1 / 2),
            child: Text(
              // One line of it, whitespace flattened - a note written as a
              // paragraph would otherwise preview as its first six words and a
              // ragged newline. Rendered down from Markdown rather than shown
              // raw: a note that opens with a heading previewed as "## Trip",
              // which spends the one line on punctuation.
              markdownPlainText(task.notes),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: T.fsMeta,
                color: T.muted,
                height: 1.35,
              ),
            ),
          ),
      ],
    );

    if (onTap == null) return body;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.radius),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: body,
      ),
    );
  }
}

class _Checkbox extends StatelessWidget {
  const _Checkbox({required this.accent, required this.onChanged});

  final Color accent;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Check off task',
      button: true,
      child: InkWell(
        onTap: onChanged,
        borderRadius: BorderRadius.circular(20),
        // A square with a dot in the workspace's colour, not a ring: a
        // plain block like everything else on the row.
        child: Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: T.text.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// How long ago [since] was, short: "5d", "3w", "4mo". Empty for no date.
String describeAge(DateTime? since, [DateTime? now]) {
  if (since == null) return '';
  final days = (now ?? DateTime.now()).difference(since).inDays;
  if (days < 14) return '${days}d';
  if (days < 60) return '${days ~/ 7}w';
  return '${days ~/ 30}mo';
}
