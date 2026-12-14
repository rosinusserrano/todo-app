// Capturing a side thought without showing anybody your tasks.
//
// On a desktop the footer field expands in place, and that is right: the window
// is yours, it is 340px wide in the corner of your own screen, and expanding
// keeps the list visible so you can see you are *not* adding a task.
//
// A phone is held in front of people. The moment this is most used is exactly
// the moment that matters - somebody recommends a book, you pull the phone out
// and write it down - and the inline field left the whole workspace on screen
// behind the keyboard: every task in it, the workspace's name, whatever you are
// behind on. A capture box that exposes your todo list to the person who prompted
// it is one you learn not to open.
//
// So on touch this takes the screen instead. Nothing but the thought being
// written. It is not a privacy feature in the security sense - anyone can close
// it - it is about what is *incidentally* on display while you type in company.
//
// Deliberately not the composer's shape (a panel with the list dimmed behind
// it): a barrier you can see through still shows the list. This is opaque and
// full height.
//
// It can take a glyph, a title and a hint because the *other* thing captured
// blind on a phone wants exactly this pane: the line added to the task you are
// on, from the home-screen quick action. Same shape, same reasoning - a phone
// pulled out mid-conversation to write one line down - so it is the same widget
// with three strings in it rather than a second copy that would drift.
//
// On a desktop it is the capture surface too (it used to be the footer's
// field, expanding in place, everywhere but the full-window calendar - two
// ways of doing one thing depending on what happened to be open). There the
// keys are the point: Enter saves and closes, Ctrl+Enter saves and clears for
// the next one, Shift+Enter is a new line ([enterSaves]). A phone keeps Enter
// as a new line: its keyboard has no Ctrl to chain with, and the buttons are
// under the thumb anyway.
//
// Full height *below the title bar*, that is. It used to start at the top of
// the window and be drawn under the bar, which is above every sheet in the
// shell's Stack - so this pane's ✕ landed exactly under the concentration-sound
// button and pressing it started a rain sample instead of closing the pane.
// Nothing is lost by stopping at [TitleBar.height]: what the pane hides is the
// workspace name and the tasks, and both of those are *below* the bar. The bar
// itself says "Todo" and holds window controls.
//
// **The mic records** (voice_recorder.dart), where there is a recorder and
// the pane was given [ThoughtSheet.canRecord]: tap to start, tap to stop,
// and the recording waits above the buttons to be listened to or thrown
// away until Save stores it with whatever was typed - or with nothing typed,
// which is the point. It used to be dictation, and the browser's
// transcripts were too garbled to keep (Marco, 2026-10-17). Saving while it
// runs stops it and keeps what was said; closing throws it away like the
// text.
//
// **A thought can carry a reminder** ([ThoughtSheet.canRemind]): "keys when
// leaving in 10 minutes" is read the way the add card reads a task's title -
// the words are highlighted, a 🔔 line says when, and the thought is stored as
// "keys when leaving" (task_keywords.dart; workspaces are not read, a thought
// has none). The bell beside the mic picks one by hand, which outranks the
// words; the line's × takes the words back into the text.
//
// **A timed notification is this pane too** ([ThoughtSheet.onAddPing], Marco
// 2026-12-14): the same words-and-a-time, read the same way, but the time is
// required (Save without one opens the bell's menu) and a ↻ beside the bell
// picks a repeat. Given [ThoughtSheet.initialText] and the rest it edits one.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../sync/models.dart' show Recur;
import '../task_keywords.dart';
import '../theme.dart';
import '../voice_clip.dart';
import '../voice_notes.dart';
import '../voice_recorder.dart';
import 'reminder_menu.dart';
import 'task_capture.dart' show KeywordController;
import 'title_bar.dart';

class ThoughtSheet extends StatefulWidget {
  const ThoughtSheet({
    super.key,
    required this.accent,
    required this.onAdd,
    required this.onClose,
    this.glyph,
    this.title,
    this.hint,
    this.enterSaves = false,
    this.canRecord = false,
    this.canRemind = false,
    this.onAddPing,
    this.initialText,
    this.initialAt,
    this.initialRecur,
  });

  /// Makes this the timed-notification pane: Save hands the words, the time
  /// (required) and the repeat (one of [Recur.rules], or null) here instead
  /// of to [onAdd].
  final Future<void> Function(String text, DateTime at, String? recur)?
  onAddPing;

  /// What a ping being edited already says.
  final String? initialText;
  final DateTime? initialAt;
  final String? initialRecur;

  bool get _ping => onAddPing != null;

  /// Offer a reminder - read from the words or picked with the bell. Only the
  /// thought pile keeps one; a note on a task is a line of text.
  final bool canRemind;

  /// Draw the mic, where this build can record. Only the thought pile keeps
  /// a recording; a note on a task is text.
  final bool canRecord;

  /// Enter saves and closes, Ctrl+Enter saves and stays for another, and
  /// Shift+Enter is the new line. Off on touch, where Enter is a new line.
  final bool enterSaves;

  final Color accent;

  /// What this pane is for, in the header. Absent for a side thought, which is
  /// what it was built for and still mostly is: that pane is deliberately
  /// plain - a field and the keyboard, nothing to read first. The quick
  /// action's note-on-a-task use passes them, because it has to say which task.
  final String? glyph;
  final String? title;

  /// The empty field's prompt. Absent means none.
  final String? hint;

  /// Returns once the thought is stored. [clip] is a recording, and comes
  /// only from a pane that [canRecord]; [remindAt] only from one that
  /// [canRemind], and the words that set it are then out of [text]. Nothing
  /// typed and nothing recorded is not a submit.
  final Future<void> Function(String text, VoiceClip? clip, DateTime? remindAt)
  onAdd;

  final VoidCallback onClose;

  @override
  State<ThoughtSheet> createState() => _ThoughtSheetState();
}

class _ThoughtSheetState extends State<ThoughtSheet> {
  late final _controller = KeywordController()
    ..parser = _parse
    ..colorOf = ((_) => widget.accent)
    ..addListener(_onText);

  /// Picked with the bell; outranks the words.
  DateTime? _remindAt;

  /// The × on a reminder read from the words: they are text again.
  bool _ignoreWords = false;

  /// A ping's repeat, one of [Recur.rules]; null is once.
  String? _recur;

  final _bellKey = GlobalKey();
  final _repeatKey = GlobalKey();

  Future<void> _pickRepeat() async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = _repeatKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null || box == null) return;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      color: T.raised,
      items: [
        for (final rule in ['', ...Recur.rules])
          PopupMenuItem(
            value: rule,
            child: Text(
              rule.isEmpty ? 'Once' : Recur.label(rule),
              style: TextStyle(
                fontSize: T.fsMenu,
                color: (rule.isEmpty ? null : rule) == _recur
                    ? widget.accent
                    : T.text,
              ),
            ),
          ),
      ],
    );
    if (chosen != null && mounted) {
      setState(() => _recur = chosen.isEmpty ? null : chosen);
    }
    if (mounted) _focus.requestFocus();
  }

  KeywordParse _parse(String text) => parseTaskKeywords(
    text,
    now: DateTime.now(),
    matchWorkspaces: false,
    matchDates:
        (widget.canRemind || widget._ping) &&
        _remindAt == null &&
        !_ignoreWords,
  );

  /// The reminder the thought would be saved with.
  DateTime? get _reminder => _remindAt ?? _controller.parse.remindAt;

  /// Read from the words rather than picked: what the × hands back.
  bool get _reminderFromWords =>
      _remindAt == null && _controller.parse.remindAt != null;

  /// A cleared field starts the next thought with the words read again.
  void _onText() {
    if (_controller.text.isEmpty && _ignoreWords) {
      _ignoreWords = false;
      _controller.invalidate();
    }
    if (mounted) setState(() {});
  }

  void _setRules(VoidCallback change) {
    setState(change);
    _controller.invalidate();
  }

  Future<void> _pickReminder() async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = _bellKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null || box == null) return;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    await showReminderMenu(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      armed: _reminder,
      onChosen: (chosen) async => _setRules(() {
        _remindAt = chosen;
        // Cleared by hand: the words do not get to set it again.
        _ignoreWords = chosen == null;
      }),
    );
    if (mounted) _focus.requestFocus();
  }

  void _dropReminder() => _setRules(() {
    _remindAt = null;
    _ignoreWords = true;
  });
  late final _focus = FocusNode(onKeyEvent: _onKey);

  /// Ahead of the field: a key the focused node handles never reaches the
  /// text input, so Enter here saves rather than also breaking the line.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!widget.enterSaves || e is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (e.logicalKey != LogicalKeyboardKey.enter &&
        e.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    // Mid-composition (an IME's candidate list) Enter picks the candidate.
    if (_controller.value.composing.isValid) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) return KeyEventResult.ignored;
    _submit(andClose: !(keys.isControlPressed || keys.isMetaPressed));
    return KeyEventResult.handled;
  }

  /// How many went in this sitting. Shown rather than the pile's total: the
  /// total is the footer's job, and while this is open the point is that the
  /// last one landed - a field that empties itself is otherwise
  /// indistinguishable from one that dropped what you typed.
  int _added = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialText != null) _controller.text = widget.initialText!;
    _remindAt = widget.initialAt;
    _recur = widget.initialRecur;
    // Asked for outright, after the first frame. The field's `autofocus`
    // only takes focus when nothing else in the scope has it, and the shell's
    // own key handler always does - so the pane opened with the caret
    // nowhere and the first thing typed went to the list behind it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _recorder?.cancel();
    _player?.stop();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Recording, since when, and what the last recording made.
  VoiceRecorder? _recorder;
  DateTime? _recordingSince;
  VoiceClip? _clip;
  String? _recordError;

  /// Ticks the elapsed time while recording.
  Stream<int>? _ticker;

  /// The app's player, held so a draft playing when the pane goes is
  /// stopped with it.
  VoiceNotes? _player;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _player = VoiceNotesScope.maybeOf(context);
  }

  Future<void> _toggleRecording() async {
    if (_recorder != null) {
      await _stopRecording();
      _focus.requestFocus();
      return;
    }
    // One recording per thought, so a second one replaces the first - which
    // is a thing to be asked, not told after (Marco, 2026-10-18).
    if (_clip != null && !await _confirmReplace()) return;
    if (!mounted || _recorder != null) return;
    final rec = VoiceRecorder();
    setState(() {
      _recorder = rec;
      _recordError = null;
    });
    try {
      await rec.start();
    } catch (reason) {
      if (!mounted || _recorder != rec) return;
      setState(() {
        _recorder = null;
        _recordError = reason == 'not-allowed'
            ? 'The microphone is not allowed for this page'
            : 'Could not record ($reason)';
      });
      return;
    }
    if (!mounted || _recorder != rec) {
      rec.cancel();
      return;
    }
    await _player?.stop();
    setState(() {
      _clip = null;
      _recordingSince = DateTime.now();
      _ticker = Stream.periodic(const Duration(seconds: 1), (i) => i);
    });
  }

  Future<bool> _confirmReplace() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: T.bgSolid,
        title: const Text(
          'Record again?',
          style: TextStyle(fontSize: T.fsMenu),
        ),
        content: const Text(
          'A new recording replaces the one you have.',
          style: TextStyle(fontSize: T.fsBody, color: T.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: T.danger),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Stop, and keep what was said as the draft's recording.
  Future<void> _stopRecording() async {
    final rec = _recorder;
    if (rec == null) return;
    setState(() {
      _recorder = null;
      _recordingSince = null;
      _ticker = null;
    });
    final clip = await rec.stop();
    if (!mounted) return;
    if (clip != null && clip.bytes.isNotEmpty) setState(() => _clip = clip);
  }

  void _discardClip() {
    _player?.stop();
    setState(() => _clip = null);
  }

  Future<void> _submit({bool andClose = true}) async {
    // Saving ends a recording and keeps it: Save is the obvious way to say
    // "done" mid-sentence.
    if (_recorder != null) await _stopRecording();
    if (!mounted) return;
    final remindAt = _reminder;
    // With the reminder read from the words, the words are out of the text.
    final text =
        (_reminderFromWords ? _controller.parse.title : _controller.text)
            .trim();
    final clip = _clip;
    if (text.isEmpty && clip == null) {
      if (andClose) widget.onClose();
      return;
    }
    if (widget._ping) {
      // A ping is a time: without one there is nothing to save yet.
      if (remindAt == null) return _pickReminder();
      final recur = _recur;
      _controller.clear();
      setState(() {
        _added++;
        _remindAt = null;
        _ignoreWords = false;
        _recur = null;
      });
      _controller.invalidate();
      await widget.onAddPing!(text, remindAt, recur);
      if (!mounted) return;
      if (andClose) {
        widget.onClose();
      } else {
        _focus.requestFocus();
      }
      return;
    }
    await _player?.stop();
    _controller.clear();
    setState(() {
      _added++;
      _clip = null;
      _remindAt = null;
      _ignoreWords = false;
    });
    _controller.invalidate();
    await widget.onAdd(text, clip, remindAt);
    if (!mounted) return;
    if (andClose) {
      widget.onClose();
    } else {
      _focus.requestFocus();
    }
  }

  /// Below this the action row is two buttons stacked on the right and the
  /// mic and bell folded behind a ⋯ - the widget's own window is 340 wide,
  /// and everything in one line left the buttons squeezed (Marco,
  /// 2026-10-21). The fold is with a keyboard only ([ThoughtSheet.enterSaves]):
  /// a phone is where voice notes are recorded, so there the mic and bell
  /// stay out and only the buttons stack.
  static const compactWidth = 440.0;

  List<Widget> get _tools => [
    if (widget.canRecord && VoiceRecorder.supported)
      Tooltip(
        message: _recorder == null ? 'Record a voice note' : 'Stop recording',
        child: Material(
          color: _recorder == null ? Colors.transparent : widget.accent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _toggleRecording,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                _recorder == null ? Icons.mic_none_rounded : Icons.stop_rounded,
                size: 22,
                color: _recorder == null ? T.muted : T.inkOn(widget.accent),
              ),
            ),
          ),
        ),
      ),
    if (widget._ping)
      Tooltip(
        message: 'Repeat',
        child: Material(
          key: _repeatKey,
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _pickRepeat,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.repeat_rounded,
                size: 22,
                color: _recur == null ? T.muted : widget.accent,
              ),
            ),
          ),
        ),
      ),
    if (widget.canRemind || widget._ping)
      Tooltip(
        message: widget._ping ? 'When' : 'Remind me',
        child: Material(
          key: _bellKey,
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _pickReminder,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                _reminder == null
                    ? Icons.notifications_none_rounded
                    : Icons.notifications_active_rounded,
                size: 22,
                color: _reminder == null ? T.muted : widget.accent,
              ),
            ),
          ),
        ),
      ),
  ];

  // Chaining, for the case this exists for: somebody lists three books at
  // you and closing between each is three taps you do not have time for.
  Widget get _saveAnother => widget.initialText != null
      ? const SizedBox.shrink()
      : Tooltip(
          message: widget.enterSaves ? 'Ctrl+Enter' : '',
          child: TextButton(
            onPressed: () => _submit(andClose: false),
            style: TextButton.styleFrom(
              foregroundColor: T.muted,
              minimumSize: const Size(0, 44),
            ),
            child: const Text(
              'Save & another',
              style: TextStyle(fontSize: T.fsLabel),
            ),
          ),
        );

  Widget get _save => FilledButton(
    onPressed: _submit,
    style: FilledButton.styleFrom(
      backgroundColor: widget.accent,
      foregroundColor: T.bgSolid,
      minimumSize: const Size(96, 44),
    ),
    child: const Text(
      'Save',
      style: TextStyle(fontSize: T.fsLabel, fontWeight: T.wMedium),
    ),
  );

  Widget _actions() => Row(
    children: [
      for (final tool in _tools) ...[tool, const SizedBox(width: T.s1)],
      _saveAnother,
      const Spacer(),
      if (widget.enterSaves)
        const Padding(
          padding: EdgeInsets.only(right: T.s2),
          child: Text(
            'Shift+Enter: new line',
            style: TextStyle(fontSize: T.fsMeta, color: T.muted),
          ),
        ),
      _save,
    ],
  );

  /// The narrow row: the tools behind a ⋯, Save & another over Save, and no
  /// Shift+Enter line - that line was what pushed the buttons together, and
  /// the key works the same without it.
  Widget _compactActions({required bool fold}) {
    final tools = _tools;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (tools.isNotEmpty && fold)
          HoverReveal(
            // A recording has to stay stoppable.
            pinned: _recorder != null,
            children: tools,
          )
        else
          for (final tool in tools) ...[tool, const SizedBox(width: T.s1)],
        const Spacer(),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [_saveAnother, _save],
        ),
      ],
    );
  }

  static const _fieldStyle = TextStyle(fontSize: T.fsMenu, height: 1.35);

  /// How many lines of [_fieldStyle] fit in [height], less the decoration's
  /// padding above and below the text.
  static int _linesIn(BuildContext context, double height) {
    if (!height.isFinite) return 1;
    final painter = TextPainter(
      text: const TextSpan(text: ' ', style: _fieldStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final line = painter.preferredLineHeight;
    painter.dispose();
    return ((height - 32) / line).floor().clamp(1, 200);
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.of(context).viewInsets.bottom;

    return Positioned(
      top: TitleBar.height,
      left: 0,
      right: 0,
      bottom: 0,
      child: Material(
        // Opaque: the workspace bar is directly under this, and a capture pane
        // that hid the tasks but not which list they were in would be missing
        // half the point.
        color: T.bgSolid,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(T.s3, T.s2, T.s2, T.s1),
                  child: Row(
                    children: [
                      if (widget.glyph != null) ...[
                        Text(
                          widget.glyph!,
                          style: const TextStyle(fontSize: 17),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: widget.title == null
                            ? const SizedBox.shrink()
                            : Text(
                                widget.title!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: T.fsMenu,
                                  fontWeight: T.wMedium,
                                  color: T.text,
                                ),
                              ),
                      ),
                      if (_added > 0)
                        Padding(
                          padding: const EdgeInsets.only(right: T.s2),
                          child: Text(
                            _added == 1 ? '1 saved' : '$_added saved',
                            style: TextStyle(
                              fontSize: T.fsMeta,
                              color: widget.accent,
                              fontWeight: T.wMedium,
                            ),
                          ),
                        ),
                      Semantics(
                        label: 'Close',
                        button: true,
                        child: InkWell(
                          onTap: widget.onClose,
                          borderRadius: BorderRadius.circular(T.radius),
                          child: const SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: T.muted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(T.s3, T.s1, T.s3, T.s1),
                    // Lines enough to fill the pane, not `expands`: the text
                    // box Flutter's web build lays over the field is the
                    // size of the text, and `expands` leaves that one line.
                    // A tap below it reached only the canvas, whose focus
                    // iOS will not raise a keyboard for; a tap on the box
                    // itself it always does (Marco, 2026-10-25).
                    child: LayoutBuilder(
                      builder: (context, box) => TextField(
                        controller: _controller,
                        focusNode: _focus,
                        autofocus: true,
                        maxLines: null,
                        minLines: _linesIn(context, box.maxHeight),
                        textAlignVertical: TextAlignVertical.top,
                        style: _fieldStyle,
                        decoration: InputDecoration(
                          hintText: widget.hint,
                          border: InputBorder.none,
                        ),
                        // Several lines are welcome: this is a box you were
                        // given the whole screen for. On a phone Enter is the
                        // new line; with a keyboard it is Shift+Enter, and
                        // Enter saves (see _onKey).
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                      ),
                    ),
                  ),
                ),
                if (_recordError != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: T.s3),
                    child: Text(
                      _recordError!,
                      style: const TextStyle(fontSize: T.fsMeta, color: T.warn),
                    ),
                  ),
                if (_reminder != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(T.s3, T.s1, T.s3, 0),
                    child: Row(
                      children: [
                        Icon(
                          Icons.notifications_active_rounded,
                          size: 16,
                          color: widget.accent,
                        ),
                        const SizedBox(width: T.s2),
                        Flexible(
                          child: Text(
                            widget._ping
                                ? [
                                    'Notifies you ${describeReminder(_reminder!)}',
                                    if (_recur != null)
                                      Recur.label(_recur!).toLowerCase(),
                                  ].join(', ')
                                : 'Reminds you ${describeReminder(_reminder!)}',
                            style: const TextStyle(
                              fontSize: T.fsLabel,
                              color: T.text,
                            ),
                          ),
                        ),
                        Tooltip(
                          message: _reminderFromWords
                              ? 'Keep those words in the thought'
                              : 'No reminder',
                          child: InkWell(
                            onTap: _dropReminder,
                            borderRadius: BorderRadius.circular(T.radius),
                            child: const SizedBox(
                              width: 32,
                              height: 32,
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
                if (_clip != null || _recordingSince != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(T.s3, T.s1, T.s3, 0),
                    child: Row(
                      children: [
                        if (_recordingSince != null)
                          _Recording(
                            since: _recordingSince!,
                            ticker: _ticker,
                            color: widget.accent,
                          )
                        else ...[
                          VoiceNoteButton(clip: _clip, accent: widget.accent),
                          const SizedBox(width: T.s1),
                          Tooltip(
                            message: 'Throw the recording away',
                            child: InkWell(
                              onTap: _discardClip,
                              borderRadius: BorderRadius.circular(T.radius),
                              child: const SizedBox(
                                width: 32,
                                height: 32,
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: T.muted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(T.s3, T.s1, T.s3, T.s3),
                  child: LayoutBuilder(
                    builder: (context, box) => box.maxWidth < compactWidth
                        ? _compactActions(fold: widget.enterSaves)
                        : _actions(),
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

/// ● 0:12 - the recording running, counted from [since].
class _Recording extends StatelessWidget {
  const _Recording({
    required this.since,
    required this.ticker,
    required this.color,
  });

  final DateTime since;
  final Stream<int>? ticker;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: ticker,
      builder: (context, _) {
        final secs = DateTime.now().difference(since).inSeconds;
        final time = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: T.s2),
            Text(
              'Recording $time',
              style: const TextStyle(
                fontSize: T.fsLabel,
                color: T.text,
                fontWeight: T.wMedium,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A ⋯ that opens into [children] - on hover with a mouse, the way the
/// dock's segments open (a short delay, so crossing it opens nothing, and a
/// grace on the way out), and on a tap anywhere. A tap outside folds it.
class HoverReveal extends StatefulWidget {
  const HoverReveal({super.key, required this.children, this.pinned = false});

  final List<Widget> children;

  /// Held open whatever the pointer does.
  final bool pinned;

  @override
  State<HoverReveal> createState() => _HoverRevealState();
}

class _HoverRevealState extends State<HoverReveal> {
  static const _openDelay = Duration(milliseconds: 150);
  static const _closeDelay = Duration(milliseconds: 300);

  bool _open = false;
  Timer? _timer;

  void _later(Duration delay, bool open) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      if (mounted) setState(() => _open = open);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = _open || widget.pinned;
    return TapRegion(
      onTapOutside: (_) {
        _timer?.cancel();
        if (_open) setState(() => _open = false);
      },
      child: MouseRegion(
        onEnter: (_) => _later(_openDelay, true),
        onExit: (_) => _later(_closeDelay, false),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.centerLeft,
          child: open
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final c in widget.children) ...[
                      c,
                      const SizedBox(width: T.s1),
                    ],
                  ],
                )
              : Tooltip(
                  message: 'More',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      _timer?.cancel();
                      setState(() => _open = true);
                    },
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        Icons.more_horiz_rounded,
                        size: 22,
                        color: T.muted,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
