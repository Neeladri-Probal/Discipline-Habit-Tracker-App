import 'dart:math' show pi;

import 'package:flutter/material.dart';

import 'core.dart';
import 'plans.dart';
import 'routine.dart';
import 'tasks.dart';

String _pct(double v) => '${(v * 100).round()}%';

Color _scoreColor(double v) => v >= 0.7
    ? AppColors.greenLight
    : (v >= 0.4 ? AppColors.amber : AppColors.red);

enum _TaskState { done, partial, missed, pending }

_TaskState _stateOf(Task t) {
  if (t.missed) return _TaskState.missed;
  if (t.isDone) return _TaskState.done;
  if (t.isPartial) return _TaskState.partial;
  return _TaskState.pending;
}

enum PlanHealth { done, onTrack, atRisk, overdue }

PlanHealth planHealth(Plan p) {
  if (p.isComplete) return PlanHealth.done;
  if (p.daysLeft < 0) return PlanHealth.overdue;
  if (p.daysLeft <= 1 || p.remaining / p.daysLeft >= 3)
    return PlanHealth.atRisk;
  return PlanHealth.onTrack;
}

class Insight {
  const Insight(this.icon, this.color, this.text);
  final IconData icon;
  final Color color;
  final String text;
}

class CategoryStat {
  CategoryStat(this.name);
  final String name;
  int count = 0;
  int progressSum = 0;
  double get completion => count == 0 ? 0 : progressSum / (count * 100);
}

class DayLoad {
  DayLoad(this.label);
  final String label;
  int done = 0;
  int pending = 0;
}

class Analysis {
  const Analysis({
    required this.tasks,
    required this.routines,
    required this.plans,
  });
  final List<Task> tasks;
  final List<Routine> routines;
  final List<Plan> plans;

  bool get isEmpty => tasks.isEmpty && routines.isEmpty && plans.isEmpty;

  int _count(_TaskState s) => tasks.where((t) => _stateOf(t) == s).length;
  int get done => _count(_TaskState.done);
  int get partial => _count(_TaskState.partial);
  int get missed => _count(_TaskState.missed);
  int get pending => _count(_TaskState.pending);

  double? get taskScore => tasks.isEmpty
      ? null
      : tasks.fold<int>(0, (s, t) => s + (t.missed ? 0 : t.progress)) /
            (tasks.length * 100);

  List<CategoryStat> get categories {
    final map = <String, CategoryStat>{};
    for (final t in tasks) {
      final c = map.putIfAbsent(t.category, () => CategoryStat(t.category));
      c.count++;
      c.progressSum += t.missed ? 0 : t.progress;
    }
    return map.values.toList()
      ..sort((a, b) => b.completion.compareTo(a.completion));
  }

  int get stepsDone => routines.fold<int>(0, (s, r) => s + r.doneCount);
  int get stepsTotal => routines.fold<int>(0, (s, r) => s + r.steps.length);
  double? get routineScore => stepsTotal == 0 ? null : stepsDone / stepsTotal;

  int get partsDone => plans.fold<int>(0, (s, p) => s + p.doneCount);
  int get partsTotal => plans.fold<int>(0, (s, p) => s + p.parts.length);
  double? get planScore => partsTotal == 0 ? null : partsDone / partsTotal;

  List<DayLoad> get workload {
    final today = DateUtils.dateOnly(DateTime.now());
    final late = DayLoad('Late');
    final days = [
      for (var i = 0; i < 7; i++)
        DayLoad(
          i == 0
              ? 'Today'
              : shortDayNames[today.add(Duration(days: i)).weekday - 1],
        ),
    ];
    for (final p in plans) {
      for (final part in p.parts) {
        final due = part.due;
        if (due == null) continue;
        final diff = DateUtils.dateOnly(due).difference(today);
        final day = (diff.inHours / 24).round();
        if (day < 0) {
          if (!part.done) late.pending++;
        } else if (day < 7) {
          if (part.done) {
            days[day].done++;
          } else {
            days[day].pending++;
          }
        }
      }
    }
    return [late, ...days];
  }

  int get taskPoints => tasks.fold<int>(0, (s, t) => s + t.earned);
  int get routinePoints => routines.fold<int>(0, (s, r) => s + r.earned);
  int get planPoints => plans.fold<int>(0, (s, p) => s + p.earned);
  int get totalPoints => taskPoints + routinePoints + planPoints;

  double get score {
    var sum = 0.0, weight = 0.0;
    void add(double? v, double w) {
      if (v != null) {
        sum += v * w;
        weight += w;
      }
    }

    add(taskScore, 0.4);
    add(routineScore, 0.3);
    add(planScore, 0.3);
    return weight == 0 ? 0 : sum / weight;
  }

  String get scoreLabel {
    final s = score;
    if (s >= 0.9) return 'Excellent';
    if (s >= 0.7) return 'Strong';
    if (s >= 0.4) return 'Building momentum';
    return 'Getting started';
  }

  List<Insight> get insights {
    if (isEmpty) {
      return const [
        Insight(
          Icons.lightbulb_outline,
          AppColors.amber,
          'Add a task, routine or plan and your analysis will show up here.',
        ),
      ];
    }
    final out = <Insight>[];

    final cats = categories;
    if (cats.isNotEmpty && cats.first.completion > 0) {
      out.add(
        Insight(
          Icons.emoji_events_outlined,
          AppColors.greenLight,
          'Your strongest area is ${cats.first.name} (${_pct(cats.first.completion)} complete).',
        ),
      );
    }
    if (cats.length > 1 && cats.last.completion < 0.5) {
      out.add(
        Insight(
          Icons.trending_down,
          AppColors.amber,
          '${cats.last.name} needs attention: only ${_pct(cats.last.completion)} complete.',
        ),
      );
    }
    if (missed > 0) {
      out.add(
        Insight(
          Icons.error_outline,
          AppColors.red,
          'You missed ${plural(missed, 'task')}. Try a smaller goal or an earlier reminder.',
        ),
      );
    }
    for (final p in plans) {
      final h = planHealth(p);
      if (h == PlanHealth.overdue || h == PlanHealth.atRisk) {
        out.add(
          Insight(
            Icons.flag_outlined,
            h == PlanHealth.overdue ? AppColors.red : AppColors.amber,
            '"${p.title}": ${deadlineText(p).toLowerCase()}, ${plural(p.remaining, 'part')} left.',
          ),
        );
      }
    }
    final weak =
        routines.where((r) => r.steps.isNotEmpty && r.progress < 0.5).toList()
          ..sort((a, b) => a.progress.compareTo(b.progress));
    if (weak.isNotEmpty) {
      out.add(
        Insight(
          Icons.schedule,
          const Color(0xFFA5A0FF),
          '"${weak.first.name}" is only ${_pct(weak.first.progress)} done so far.',
        ),
      );
    }
    if (out.isEmpty) {
      out.add(
        const Insight(
          Icons.thumb_up_alt_outlined,
          AppColors.greenLight,
          'Everything is on track. Keep it up!',
        ),
      );
    }
    return out.take(5).toList();
  }
}

class StatsPage extends StatelessWidget {
  const StatsPage({
    super.key,
    required this.tasks,
    required this.routines,
    required this.plans,
  });
  final List<Task> tasks;
  final List<Routine> routines;
  final List<Plan> plans;

  @override
  Widget build(BuildContext context) {
    final a = Analysis(tasks: tasks, routines: routines, plans: plans);
    const gap = SizedBox(height: 14);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        const Text(
          'Analysis',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const Text(
          'How you are doing right now',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        _ScoreCard(a),
        gap,
        Row(
          children: [
            Expanded(
              child: _StatCard(
                icon: Icons.star_rounded,
                color: AppColors.amber,
                value: '${a.totalPoints}',
                label: 'Points earned',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                icon: Icons.check_circle_outline,
                color: AppColors.greenLight,
                value: a.taskScore == null ? '–' : _pct(a.taskScore!),
                label: 'Task completion',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _StatCard(
                icon: Icons.repeat,
                color: const Color(0xFFA5A0FF),
                value: '${a.stepsDone}/${a.stepsTotal}',
                label: 'Routine steps',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                icon: Icons.flag_outlined,
                color: AppColors.amber,
                value: '${a.partsDone}/${a.partsTotal}',
                label: 'Plan parts',
              ),
            ),
          ],
        ),
        gap,
        _Panel(
          title: 'Insights',
          child: Column(
            children: [
              for (final i in a.insights)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(i.icon, size: 18, color: i.color),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          i.text,
                          style: const TextStyle(fontSize: 13, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (!a.isEmpty) ...[
          gap,
          _Panel(
            title: 'Points by source',
            trailing: '${a.totalPoints} pts',
            child: _BarChart(
              maxValue: _maxOf([
                a.taskPoints.toDouble(),
                a.routinePoints.toDouble(),
                a.planPoints.toDouble(),
              ], 1),
              bars: [
                _BarData(
                  label: 'Tasks',
                  topText: '${a.taskPoints}',
                  parts: [_Part(a.taskPoints.toDouble(), AppColors.greenLight)],
                ),
                _BarData(
                  label: 'Routines',
                  topText: '${a.routinePoints}',
                  parts: [
                    _Part(a.routinePoints.toDouble(), const Color(0xFFA5A0FF)),
                  ],
                ),
                _BarData(
                  label: 'Plans',
                  topText: '${a.planPoints}',
                  parts: [_Part(a.planPoints.toDouble(), AppColors.amber)],
                ),
              ],
            ),
          ),
          gap,
          _Panel(
            title: 'Tasks',
            trailing: '${tasks.length} total',
            child: tasks.isEmpty
                ? const _EmptyLine('No tasks yet.')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _DonutChart(
                            size: 120,
                            centerTop: '${tasks.length}',
                            centerBottom: tasks.length == 1 ? 'task' : 'tasks',
                            segments: [
                              _Seg(a.done, AppColors.greenLight),
                              _Seg(a.partial, AppColors.amber),
                              _Seg(a.missed, AppColors.red),
                              _Seg(a.pending, const Color(0xFF3A4363)),
                            ],
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: _StatusList([
                              (AppColors.greenLight, 'Done', a.done),
                              (AppColors.amber, 'Partial', a.partial),
                              (AppColors.red, 'Missed', a.missed),
                              (const Color(0xFF3A4363), 'Pending', a.pending),
                            ]),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Completion by category',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                      const SizedBox(height: 10),
                      _BarChart(
                        maxValue: 1,
                        bars: [
                          for (final c in a.categories)
                            _BarData(
                              label: c.name,
                              topText: _pct(c.completion),
                              parts: [
                                _Part(c.completion, _scoreColor(c.completion)),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
          gap,
          _Panel(
            title: 'Routines',
            trailing: '${a.stepsDone}/${a.stepsTotal} steps',
            child: routines.isEmpty
                ? const _EmptyLine('No routines yet.')
                : Column(
                    children: [
                      for (final r in routines)
                        _BarRow(
                          label: r.name,
                          value: r.progress,
                          color: r.isComplete
                              ? AppColors.greenLight
                              : const Color(0xFFA5A0FF),
                          trailing: '${r.doneCount}/${r.steps.length}',
                        ),
                    ],
                  ),
          ),
          gap,
          _Panel(
            title: 'Upcoming workload',
            trailing: 'plan parts, next 7 days',
            child: a.partsTotal == 0
                ? const _EmptyLine(
                    'Add a plan with due dates to see your workload.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _BarChart(
                        maxValue: _maxOf(
                          a.workload.map(
                            (d) => (d.done + d.pending).toDouble(),
                          ),
                          2,
                        ),
                        bars: [
                          for (final d in a.workload)
                            _BarData(
                              label: d.label,
                              topText: d.done + d.pending == 0
                                  ? null
                                  : '${d.done + d.pending}',
                              parts: d.label == 'Late'
                                  ? [_Part(d.pending.toDouble(), AppColors.red)]
                                  : [
                                      _Part(
                                        d.done.toDouble(),
                                        AppColors.greenLight,
                                      ),
                                      _Part(
                                        d.pending.toDouble(),
                                        AppColors.amber,
                                      ),
                                    ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _Legend([
                        (AppColors.greenLight, 'Done'),
                        (AppColors.amber, 'To do'),
                        (AppColors.red, 'Late'),
                      ]),
                    ],
                  ),
          ),
          gap,
          _Panel(
            title: 'Plans',
            trailing: '${plans.length} total',
            child: plans.isEmpty
                ? const _EmptyLine('No plans yet.')
                : Column(children: [for (final p in plans) _PlanRow(plan: p)]),
          ),
        ],
        const SizedBox(height: 14),
        const Text(
          'Screen-time analysis is coming soon.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
      ],
    );
  }
}

class _ScoreCard extends StatelessWidget {
  const _ScoreCard(this.a);
  final Analysis a;

  @override
  Widget build(BuildContext context) {
    final color = _scoreColor(a.score);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            height: 92,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  value: a.score,
                  strokeWidth: 10,
                  backgroundColor: AppColors.border,
                  color: color,
                ),
                Center(
                  child: Text(
                    '${(a.score * 100).round()}',
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Overall score',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                const SizedBox(height: 2),
                Text(
                  a.isEmpty ? 'No data yet' : a.scoreLabel,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: a.isEmpty ? AppColors.text : color,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Based on your tasks, routines and plans',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final Color color;
  final String value, label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.card,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});
  final String title;
  final String? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.card,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            if (trailing != null)
              Text(
                trailing!,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

class _EmptyLine extends StatelessWidget {
  const _EmptyLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 13, color: AppColors.muted));
}

class _Seg {
  const _Seg(this.value, this.color);
  final int value;
  final Color color;
}

class _Legend extends StatelessWidget {
  const _Legend(this.items);
  final List<(Color, String)> items;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 14,
    runSpacing: 6,
    children: [
      for (final it in items)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: it.$1, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              it.$2,
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
        ),
    ],
  );
}

class _BarRow extends StatelessWidget {
  const _BarRow({
    required this.label,
    required this.value,
    required this.color,
    required this.trailing,
  });
  final String label, trailing;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value,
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
            trailing,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ),
      ],
    ),
  );
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({required this.plan});
  final Plan plan;

  @override
  Widget build(BuildContext context) {
    final h = planHealth(plan);
    final (label, fg, bg) = switch (h) {
      PlanHealth.done => (
        'Done',
        AppColors.greenLight,
        const Color(0xFF123524),
      ),
      PlanHealth.onTrack => (
        'On track',
        const Color(0xFFA5A0FF),
        const Color(0xFF1C1A3D),
      ),
      PlanHealth.atRisk => (
        'At risk',
        AppColors.amber,
        const Color(0xFF2A2010),
      ),
      PlanHealth.overdue => ('Overdue', AppColors.red, const Color(0xFF2A1519)),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(label, style: TextStyle(fontSize: 11, color: fg)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: plan.progress,
              minHeight: 8,
              backgroundColor: AppColors.border,
              color: fg,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${plan.doneCount}/${plan.parts.length} parts · ${paceText(plan)}',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

double _maxOf(Iterable<double> values, double atLeast) {
  var m = atLeast;
  for (final v in values) {
    if (v > m) m = v;
  }
  return m;
}

class _Part {
  const _Part(this.value, this.color);
  final double value;
  final Color color;
}

class _BarData {
  const _BarData({required this.label, required this.parts, this.topText});
  final String label;
  final String? topText;
  final List<_Part> parts;
}

class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.bars,
    required this.maxValue,
    this.height = 130,
  });
  final List<_BarData> bars;
  final double maxValue;
  final double height;

  static const _topPad = 18.0;
  static const _labelH = 24.0;

  Widget _column(_BarData b, double t) {
    final scale = maxValue <= 0 ? 0.0 : height / maxValue;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (b.topText != null)
          Text(
            b.topText!,
            maxLines: 1,
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        const SizedBox(height: 2),
        FractionallySizedBox(
          widthFactor: 0.56,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final p in b.parts.reversed)
                  if (p.value > 0)
                    Container(height: p.value * scale * t, color: p.color),
              ],
            ),
          ),
        ),
        SizedBox(
          height: _labelH,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Text(
              b.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _topPad + height + _labelH,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _GridPainter(top: _topPad, plotHeight: height),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutCubic,
            builder: (context, t, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [for (final b in bars) Expanded(child: _column(b, t))],
            ),
          ),
        ],
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.top, required this.plotHeight});
  final double top, plotHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = top + plotHeight * (1 - i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.top != top || old.plotHeight != plotHeight;
}

class _DonutChart extends StatelessWidget {
  const _DonutChart({
    required this.segments,
    required this.size,
    required this.centerTop,
    required this.centerBottom,
  });
  final List<_Seg> segments;
  final double size;
  final String centerTop, centerBottom;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        CustomPaint(size: Size.square(size), painter: _DonutPainter(segments)),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              centerTop,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            Text(
              centerBottom,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ],
        ),
      ],
    ),
  );
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter(this.segments);
  final List<_Seg> segments;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.16;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = AppColors.border;
    canvas.drawArc(rect, 0, 2 * pi, false, paint);

    final total = segments.fold<int>(0, (s, e) => s + e.value);
    if (total == 0) return;
    final shown = segments.where((x) => x.value > 0).length;
    final gap = shown > 1 ? 0.05 : 0.0;
    var start = -pi / 2;
    for (final seg in segments) {
      if (seg.value == 0) continue;
      final sweep = 2 * pi * seg.value / total;
      paint.color = seg.color;
      canvas.drawArc(
        rect,
        start + gap / 2,
        sweep > gap ? sweep - gap : sweep,
        false,
        paint,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => true;
}

class _StatusList extends StatelessWidget {
  const _StatusList(this.items);
  final List<(Color, String, int)> items;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final it in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: it.$1, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(it.$2, style: const TextStyle(fontSize: 13)),
              ),
              Text(
                '${it.$3}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
