import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth.dart';
import 'core.dart';
import 'shared.dart';
import 'stats.dart';

class PartnerStats {
  const PartnerStats({
    this.name,
    required this.points,
    required this.score,
    required this.tasksDone,
    required this.tasksTotal,
    this.shared = true,
  });
  final String? name;
  final int points;
  final double score;
  final int tasksDone;
  final int tasksTotal;
  final bool shared;
}

class PartnerLink {
  const PartnerLink({
    required this.pairId,
    required this.partnerUid,
    required this.name,
    this.since,
  });
  final String pairId;
  final String partnerUid;
  final String name;
  final DateTime? since;
}

class Partner {
  const Partner({required this.name, this.since, this.stats});
  final String name;
  final DateTime? since;
  final PartnerStats? stats;

  bool get hasStats => stats != null;
  bool get shared => stats?.shared ?? true;
  int get points => stats?.points ?? 0;
  double get score => stats?.score ?? 0;
  int get tasksDone => stats?.tasksDone ?? 0;
  int get tasksTotal => stats?.tasksTotal ?? 0;
}

class PartnerMessage {
  const PartnerMessage(this.text, {required this.fromMe, required this.at});
  final String text;
  final bool fromMe;
  final DateTime at;
}

class PartnerException implements Exception {
  const PartnerException(this.message);
  final String message;
}

abstract class PartnerBackend {
  Future<String> loadMyCode();
  Future<bool> loadShare();
  Future<void> saveShare(bool share);

  Stream<PartnerLink?> watchLink();
  Stream<PartnerStats?> watchStats(PartnerLink link);
  Stream<List<PartnerMessage>> watchMessages(PartnerLink link);

  Future<void> connect(String code);
  Future<void> disconnect(PartnerLink link);
  Future<void> publishStats(PartnerLink link, PartnerStats mine);
  Future<void> sendNudge(PartnerLink link, String text);
}

class FirebasePartnerBackend implements PartnerBackend {
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  String get _myName => AuthService.displayName;

  static const _chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String _randomCode() {
    final r = Random();
    return List.generate(6, (_) => _chars[r.nextInt(_chars.length)]).join();
  }

  DocumentReference<Map<String, dynamic>> _marker(String uid) =>
      _db.collection('partners').doc(uid);

  DocumentReference<Map<String, dynamic>> get _settings =>
      _db.collection('users').doc(_uid).collection('settings').doc('partner');

  CollectionReference<Map<String, dynamic>> _msgs(String pairId) =>
      _db.collection('pairs').doc(pairId).collection('messages');

  DocumentReference<Map<String, dynamic>> _stats(String pairId, String uid) =>
      _db.collection('pairs').doc(pairId).collection('stats').doc(uid);

  @override
  Future<String> loadMyCode() async {
    final invites = _db.collection('invites');
    final mine = await invites.where('uid', isEqualTo: _uid).limit(1).get();
    if (mine.docs.isNotEmpty) {
      final doc = mine.docs.first;
      if (doc.data()['name'] != _myName) {
        await doc.reference.update({'name': _myName});
      }
      return doc.id;
    }
    for (var i = 0; i < 5; i++) {
      final code = _randomCode();
      final ref = invites.doc(code);
      final created = await _db.runTransaction<bool>((tx) async {
        if ((await tx.get(ref)).exists) return false;
        tx.set(ref, {'uid': _uid, 'name': _myName});
        return true;
      });
      if (created) return code;
    }
    throw StateError('Could not create an invite code');
  }

  @override
  Future<bool> loadShare() async =>
      ((await _settings.get()).data()?['share'] as bool?) ?? true;

  @override
  Future<void> saveShare(bool share) => _settings.set({'share': share});

  @override
  Stream<PartnerLink?> watchLink() => _marker(_uid).snapshots().map((snap) {
    final d = snap.data();
    if (d == null) return null;
    return PartnerLink(
      pairId: d['pairId'] as String,
      partnerUid: d['partnerUid'] as String,
      name: d['partnerName'] as String? ?? 'Partner',
      since: (d['since'] as Timestamp?)?.toDate(),
    );
  });

  @override
  Stream<PartnerStats?> watchStats(PartnerLink link) =>
      _stats(link.pairId, link.partnerUid).snapshots().map((snap) {
        final d = snap.data();
        if (d == null) return null;
        return PartnerStats(
          name: d['name'] as String?,
          points: (d['points'] as num?)?.toInt() ?? 0,
          score: (d['score'] as num?)?.toDouble() ?? 0,
          tasksDone: (d['tasksDone'] as num?)?.toInt() ?? 0,
          tasksTotal: (d['tasksTotal'] as num?)?.toInt() ?? 0,
          shared: d['shared'] as bool? ?? true,
        );
      });

  @override
  Stream<List<PartnerMessage>> watchMessages(
    PartnerLink link,
  ) => _msgs(link.pairId)
      .orderBy('at')
      .limitToLast(30)
      .snapshots()
      .map(
        (snap) => [
          for (final d in snap.docs)
            PartnerMessage(
              d.data()['text'] as String? ?? '',
              fromMe: d.data()['from'] == _uid,
              at: (d.data()['at'] as Timestamp?)?.toDate() ?? DateTime.now(),
            ),
        ],
      );

  @override
  Future<void> connect(String code) async {
    final invite = (await _db.collection('invites').doc(code).get()).data();
    if (invite == null) {
      throw const PartnerException(
        'No one has this code. Check it and try again.',
      );
    }
    final partnerUid = invite['uid'] as String;
    if (partnerUid == _uid) {
      throw const PartnerException(
        'That is your own code. Send it to a friend instead.',
      );
    }
    if ((await _marker(_uid).get()).exists) {
      throw const PartnerException(
        'You already have a partner. Disconnect first.',
      );
    }
    if ((await _marker(partnerUid).get()).exists) {
      throw const PartnerException('This person already has a partner.');
    }

    final pairId = newId();
    final now = FieldValue.serverTimestamp();
    final batch = _db.batch();
    batch.set(_marker(_uid), {
      'pairId': pairId,
      'partnerUid': partnerUid,
      'partnerName': invite['name'] ?? 'Partner',
      'since': now,
    });
    batch.set(_marker(partnerUid), {
      'pairId': pairId,
      'partnerUid': _uid,
      'partnerName': _myName,
      'since': now,
    });
    try {
      await batch.commit().timeout(const Duration(seconds: 15));
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const PartnerException(
          'Could not connect. One of you may already have a partner.',
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> disconnect(PartnerLink link) async {
    try {
      final msgs = await _msgs(link.pairId).get();
      final cleanup = _db.batch();
      for (final d in msgs.docs) {
        cleanup.delete(d.reference);
      }
      cleanup.delete(_stats(link.pairId, _uid));
      await cleanup.commit().timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Partner cleanup failed: $e');
    }
    final batch = _db.batch();
    batch.delete(_marker(_uid));
    batch.delete(_marker(link.partnerUid));
    await batch.commit();
  }

  @override
  Future<void> publishStats(PartnerLink link, PartnerStats mine) =>
      _stats(link.pairId, _uid).set({
        'name': _myName,
        'shared': mine.shared,
        if (mine.shared) ...{
          'points': mine.points,
          'score': mine.score,
          'tasksDone': mine.tasksDone,
          'tasksTotal': mine.tasksTotal,
        },
        'updatedAt': FieldValue.serverTimestamp(),
      });

  @override
  Future<void> sendNudge(PartnerLink link, String text) =>
      _msgs(link.pairId)
          .add({'from': _uid, 'text': text, 'at': FieldValue.serverTimestamp()})
          .then((_) {});
}

class PartnerController extends ChangeNotifier {
  PartnerController(this._backend);

  final PartnerBackend _backend;

  String? myCode;
  Partner? partner;
  List<PartnerMessage> messages = const [];
  bool shareProgress = true;
  bool connecting = false;
  String? error;

  PartnerLink? _link;
  PartnerStats? _partnerStats;
  PartnerStats? _mine;
  StreamSubscription<PartnerLink?>? _linkSub;
  StreamSubscription<PartnerStats?>? _statsSub;
  StreamSubscription<List<PartnerMessage>>? _msgSub;
  Timer? _debounce;
  bool _disposed = false;

  String get prettyCode {
    final c = myCode;
    if (c == null) return '------';
    return '${c.substring(0, 3)}-${c.substring(3)}';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    await _linkSub?.cancel();
    try {
      myCode = await _backend.loadMyCode();
      shareProgress = await _backend.loadShare();
      error = null;
    } catch (e) {
      debugPrint('Partner setup failed: $e');
      error = 'Could not load your invite code. Check your connection.';
    }
    _linkSub = _backend.watchLink().listen(
      _onLink,
      onError: (Object e) => debugPrint('Partner link error: $e'),
    );
    _notify();
  }

  void _onLink(PartnerLink? link) {
    final changed = _link?.pairId != link?.pairId;
    _link = link;
    if (changed) {
      _statsSub?.cancel();
      _msgSub?.cancel();
      _statsSub = null;
      _msgSub = null;
      _partnerStats = null;
      messages = const [];
      if (link != null) {
        _statsSub = _backend.watchStats(link).listen((s) {
          _partnerStats = s;
          _rebuild();
        }, onError: (Object e) => debugPrint('Partner stats error: $e'));
        _msgSub = _backend.watchMessages(link).listen((m) {
          messages = m;
          _notify();
        }, onError: (Object e) => debugPrint('Partner messages error: $e'));
        _publishNow();
      }
    }
    _rebuild();
  }

  void _rebuild() {
    final l = _link;
    partner = l == null
        ? null
        : Partner(
            name: _partnerStats?.name ?? l.name,
            since: l.since,
            stats: _partnerStats,
          );
    _notify();
  }

  void updateMine(Analysis a) {
    _mine = PartnerStats(
      points: a.totalPoints,
      score: a.score,
      tasksDone: a.done,
      tasksTotal: a.tasks.length,
    );
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), _publishNow);
  }

  void _publishNow() {
    final link = _link, mine = _mine;
    if (link == null || mine == null) return;
    final out = shareProgress
        ? mine
        : const PartnerStats(
            points: 0,
            score: 0,
            tasksDone: 0,
            tasksTotal: 0,
            shared: false,
          );
    _backend
        .publishStats(link, out)
        .catchError((Object e) => debugPrint('Publishing stats failed: $e'));
  }

  Future<void> connect(String input) async {
    final code = input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (code.length != 6) {
      error = 'A code has 6 letters or numbers.';
      _notify();
      return;
    }
    if (code == myCode) {
      error = 'That is your own code. Send it to a friend instead.';
      _notify();
      return;
    }
    connecting = true;
    error = null;
    _notify();
    try {
      await _backend.connect(code);
    } on PartnerException catch (e) {
      error = e.message;
    } on TimeoutException {
      error = 'No internet connection. Try again when you are online.';
    } catch (e) {
      debugPrint('Partner connect failed: $e');
      error = 'Could not connect. Check the code and your connection.';
    }
    connecting = false;
    _notify();
  }

  Future<void> disconnect() async {
    final l = _link;
    if (l == null) return;
    try {
      await _backend.disconnect(l);
    } catch (e) {
      debugPrint('Partner disconnect failed: $e');
      error = 'Could not disconnect. Try again.';
      _notify();
    }
  }

  Future<void> sendNudge(String text) async {
    final l = _link;
    if (l == null) return;
    try {
      await _backend.sendNudge(l, text);
    } catch (e) {
      debugPrint('Nudge failed: $e');
    }
  }

  void setShare(bool value) {
    shareProgress = value;
    _notify();
    _backend
        .saveShare(value)
        .catchError((Object e) => debugPrint('Saving privacy failed: $e'));
    _publishNow();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _linkSub?.cancel();
    _statsSub?.cancel();
    _msgSub?.cancel();
    super.dispose();
  }
}

class PartnerPage extends StatefulWidget {
  const PartnerPage({super.key, required this.controller, required this.me});
  final PartnerController controller;
  final Analysis me;

  @override
  State<PartnerPage> createState() => _PartnerPageState();
}

class _PartnerPageState extends State<PartnerPage> {
  static const _lav = Color(0xFFA5A0FF);
  static const _presets = [
    'You can do it!',
    'Keep your streak alive',
    "Did you finish today's tasks?",
    'Proud of you!',
    "Let's check in tonight",
  ];

  final _codeField = TextEditingController();

  PartnerController get c => widget.controller;

  @override
  void dispose() {
    _codeField.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    final code = c.myCode;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Invite code copied')));
  }

  Future<void> _connect() async {
    await c.connect(_codeField.text);
    if (c.partner != null && mounted) _codeField.clear();
  }

  Future<void> _confirmDisconnect(Partner p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Disconnect partner?'),
        content: Text(
          'You and ${p.name} will no longer see each other\'s progress.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (ok == true) await c.disconnect();
  }

  void _nudge(Partner p, String text) {
    c.sendNudge(text);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Nudge sent to ${p.name}')));
  }

  @override
  Widget build(BuildContext context) {
    final p = c.partner;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        const Text(
          'Partner',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const Text(
          'Stay accountable together',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        if (p == null) ..._notConnected() else ..._connected(p),
      ],
    );
  }

  List<Widget> _notConnected() => [
    Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1A3D),
        border: Border.all(color: const Color(0xFF3F3A9A)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.group_add_outlined, size: 28, color: _lav),
          SizedBox(height: 10),
          Text(
            'Find your accountability partner',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 6),
          Text(
            'Pair up with a friend. You can see each other\'s progress and send nudges to keep each other going.',
            style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.4),
          ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    _Box(
      title: 'Your invite code',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                c.prettyCode,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Copy code',
                onPressed: _copy,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF1E2440),
                  fixedSize: const Size(44, 44),
                ),
                icon: const Icon(Icons.copy, size: 18),
              ),
            ],
          ),
          const Text(
            'Send this code to your friend.',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    _Box(
      title: "Enter your partner's code",
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _codeField,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
              LengthLimitingTextInputFormatter(7),
            ],
            style: const TextStyle(fontSize: 16, letterSpacing: 2),
            onSubmitted: (_) => _connect(),
            decoration: fieldDec('e.g. K7M-2QX', error: c.error),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: c.connecting ? null : _connect,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.green,
                foregroundColor: const Color(0xFF06210F),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: c.connecting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link, size: 18),
              label: Text(c.connecting ? 'Connecting...' : 'Connect'),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Your partner sees your name, points and scores. Never your task names.',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    ),
  ];

  List<Widget> _connected(Partner p) {
    final me = widget.me;
    final myTasks = me.tasks.isEmpty ? 0.0 : me.done / me.tasks.length;
    final theirTasks = p.tasksTotal == 0 ? 0.0 : p.tasksDone / p.tasksTotal;
    final diff = me.totalPoints - p.points;
    final lead = diff > 0
        ? 'You lead by ${plural(diff, 'point')}. Keep going!'
        : diff < 0
        ? '${p.name} leads by ${plural(-diff, 'point')}. Time to catch up!'
        : 'You are tied. Who goes first?';
    final recent = c.messages.length > 8
        ? c.messages.sublist(c.messages.length - 8)
        : c.messages;

    return [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
        decoration: BoxDecoration(
          color: AppColors.card,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.primary,
              child: Text(
                p.name[0],
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    p.since == null
                        ? 'Connected'
                        : 'Connected since ${fmtDate(p.since!)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'More',
              color: AppColors.card,
              icon: const Icon(Icons.more_vert, color: AppColors.muted),
              onSelected: (_) => _confirmDisconnect(p),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'disconnect',
                  child: Row(
                    children: [
                      Icon(Icons.link_off, size: 18, color: AppColors.red),
                      SizedBox(width: 10),
                      Text(
                        'Disconnect',
                        style: TextStyle(color: AppColors.red),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _Box(
        title: 'You vs ${p.name}',
        subtitle: p.hasStats && p.shared ? lead : null,
        child: !p.shared
            ? Text(
                '${p.name} is not sharing progress right now.',
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              )
            : !p.hasStats
            ? Text(
                "Waiting for ${p.name}'s first update...",
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              )
            : Column(
                children: [
                  _CompareRow(
                    label: 'Points',
                    theirName: p.name,
                    you: me.totalPoints.toDouble(),
                    them: p.points.toDouble(),
                    youText: '${me.totalPoints}',
                    themText: '${p.points}',
                  ),
                  const SizedBox(height: 14),
                  _CompareRow(
                    label: 'Overall score',
                    theirName: p.name,
                    you: me.score,
                    them: p.score,
                    youText: '${(me.score * 100).round()}',
                    themText: '${(p.score * 100).round()}',
                  ),
                  const SizedBox(height: 14),
                  _CompareRow(
                    label: 'Tasks done',
                    theirName: p.name,
                    you: myTasks,
                    them: theirTasks,
                    youText: '${me.done}/${me.tasks.length}',
                    themText: '${p.tasksDone}/${p.tasksTotal}',
                  ),
                ],
              ),
      ),
      const SizedBox(height: 14),
      _Box(
        title: 'Send a nudge',
        subtitle: 'A small push can save a streak.',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _presets)
              PillChip(label: t, selected: false, onTap: () => _nudge(p, t)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _Box(
        title: 'Recent',
        child: recent.isEmpty
            ? const Text(
                'No nudges yet. Send the first one!',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              )
            : Column(children: [for (final m in recent) _Bubble(m)]),
      ),
      const SizedBox(height: 14),
      _Box(
        title: 'Privacy',
        child: Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Share my progress',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Your partner sees only your points and scores, never your task names.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ],
              ),
            ),
            Switch(
              value: c.shareProgress,
              onChanged: c.setShare,
              thumbColor: const WidgetStatePropertyAll(Colors.white),
              trackColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.selected)
                    ? AppColors.green
                    : AppColors.line,
              ),
            ),
          ],
        ),
      ),
    ];
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.card,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

class _CompareRow extends StatelessWidget {
  const _CompareRow({
    required this.label,
    required this.theirName,
    required this.you,
    required this.them,
    required this.youText,
    required this.themText,
  });
  final String label, theirName, youText, themText;
  final double you, them;

  Widget _bar(String name, double v, double top, String text, Color color) =>
      Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: top == 0 ? 0 : v / top,
                minHeight: 8,
                backgroundColor: AppColors.border,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 46,
            child: Text(
              text,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final top = max(you, them);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 6),
        _bar('You', you, top, youText, const Color(0xFFA5A0FF)),
        const SizedBox(height: 6),
        _bar(theirName, them, top, themText, AppColors.amber),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m);
  final PartnerMessage m;

  @override
  Widget build(BuildContext context) => Align(
    alignment: m.fromMe ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: m.fromMe ? const Color(0xFF1C1A3D) : AppColors.field,
        border: Border.all(
          color: m.fromMe ? const Color(0xFF3F3A9A) : AppColors.border,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(m.text, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 2),
          Text(
            TimeOfDay.fromDateTime(m.at).format(context),
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
    ),
  );
}
