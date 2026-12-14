import 'package:flutter/material.dart';

/// The connected, end-to-end Otto workflow shown in the redesign.
///
/// The two rows intentionally run in opposite directions: steps 01–04 run
/// left-to-right, then the user continues at 05 on the lower right and returns
/// left through 08. Recovery routes keep the same repo and review context.
class ConnectedHappyPath extends StatelessWidget {
  const ConnectedHappyPath({super.key, this.onOpen});
  final ValueChanged<String>? onOpen;

  static const _accent = Color(0xFF4FBFED);
  static const _text = Color(0xFFF0F3F5);
  static const _muted = Color(0xFFB0BABF);
  static const _warning = Color(0xFFE8C259);
  static const _error = Color(0xFFE87866);

  static const _steps = <_JourneyStep>[
    _JourneyStep(
      number: '01',
      category: 'AUTH + READINESS',
      title: 'Sign in and get ready',
      description:
          'Choose GitHub or Google. Otto checks Git and the local daemon automatically; repository selection opens after both are ready.',
      link: 'JOURNEY 01 · ONBOARDING & AUTH',
    ),
    _JourneyStep(
      number: '02',
      category: 'REPOSITORY',
      title: 'Open the right workspace',
      description:
          'Select the sample project and its session. Keep the repository, branch and draft context visible as the work continues.',
      link: 'JOURNEY 02 · REPOSITORY & SESSION',
    ),
    _JourneyStep(
      number: '03',
      category: 'REQUEST + SCOPE',
      title: 'Ask Otto to check slice #43',
      description:
          'Pin the same base and selected hunks: diff/tokenizer.go (+14/−9) and diff/tokenizer_test.go (+8/−5). Total scope: 36/80 LOC.',
      link: 'JOURNEYS 03–04 · PLAN & PREPARE',
    ),
    _JourneyStep(
      number: '04',
      category: 'CHECKS',
      title: 'Run and review checks',
      description:
          'Run go test ./diff/... on the pinned base. The happy path reaches 6/6 passing; any failed result follows the recovery row below.',
      link: 'JOURNEY 06 · RUN SLICE CHECKS',
    ),
    _JourneyStep(
      number: '05',
      category: 'LOCAL COMMIT',
      title: 'Approve the selected-hunk commit',
      description:
          'Review the same slice, files, hunks and base; approve commit 7c1e9ab locally. Publish remains a separate explicit confirmation.',
      link: 'JOURNEYS 03–04 · COMMIT REVIEW',
    ),
    _JourneyStep(
      number: '06',
      category: 'DESTINATION',
      title: 'Review the publish preview',
      description:
          'Push to origin and open or update three stacked draft PRs: atomic-1 → main; atomic-2-diff → atomic-1; atomic-3-tests → atomic-2-diff.',
      link: 'JOURNEY 07 · REVIEW & PUBLISH',
    ),
    _JourneyStep(
      number: '07',
      category: 'RESULTS',
      title: 'Confirm branch outcomes',
      description:
          'Show each branch as pushed, rejected or unknown. If any state is unknown, fetch origin first; retry only after the remote result is clear.',
      link: 'JOURNEY 07 · PUBLISH RESULTS',
    ),
    _JourneyStep(
      number: '08',
      category: 'RETURN',
      title: 'Return to the updated stack',
      description:
          'Back to stack opens the same sample project context, with branch order, remote state and draft PR links updated.',
      link: 'JOURNEY 05 · REVIEW THE STACK',
    ),
  ];

  static const _recoveries = <_RecoveryRoute>[
    _RecoveryRoute(
      title: 'Sign-in or readiness error',
      action: 'RETRY AUTH / CHECK',
      detail:
          'Wrong credentials or provider/network failure → retry or switch provider. Missing Git or disconnected daemon → set up/reconnect, re-check, then continue to repository selection.',
      color: _warning,
    ),
    _RecoveryRoute(
      title: 'Checks or stale proposal',
      action: 'PATCH / RERUN',
      detail:
          'A failing check keeps the selected repository, slice #43, both files, hunks and base 8f2c1a9 pinned. Inspect the failure, update the diff, rerun checks, then review fresh results and approve again.',
      color: _error,
    ),
    _RecoveryRoute(
      title: 'Partial or unknown publish',
      action: 'FETCH / RESUME',
      detail:
          'List branch outcomes before retry. Unknown means no push retry; fetch origin, confirm the first absent branch, then resume there. Keep successful branches and PRs intact.',
      color: _warning,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF131516),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('OTTO  /  TRUE JOURNEY',
                style: TextStyle(
                    color: _accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .7)),
            const SizedBox(height: 8),
            const Text('Connected journey',
                style: TextStyle(
                    color: _text, fontSize: 28, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text(
                'The cards show a sample project and slice #43. Select a step to open the corresponding view in your workspace.',
                style: TextStyle(color: _muted, fontSize: 13, height: 1.5)),
            const SizedBox(height: 12),
            const _JourneyScope(),
            const SizedBox(height: 24),
            LayoutBuilder(builder: (context, constraints) {
              if (constraints.maxWidth >= 1480) {
                return Column(children: [
                  _wideFlowRow(_steps.take(4).toList(), forward: true),
                  const SizedBox(height: 14),
                  _wideFlowRow(_steps.skip(4).toList().reversed.toList(),
                      forward: false),
                ]);
              }
              final columns = constraints.maxWidth >= 720 ? 2 : 1;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _FlowDirection(
                      label: '01 → 04', direction: Icons.arrow_forward),
                  const SizedBox(height: 8),
                  _stepGrid(context, _steps.take(4).toList(), columns),
                  const SizedBox(height: 14),
                  const _FlowDirection(
                      label: '05 ← 08', direction: Icons.arrow_back),
                  const SizedBox(height: 8),
                  _stepGrid(context, _steps.skip(4).toList().reversed.toList(),
                      columns),
                ],
              );
            }),
            const SizedBox(height: 24),
            const Text('When a step fails, keep its context and return point',
                style: TextStyle(
                    color: _text, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1200
                  ? 3
                  : (constraints.maxWidth >= 680 ? 2 : 1);
              return _recoveryGrid(columns);
            }),
            const SizedBox(height: 16),
            const Text(
                'SIDE PATHS  ·  Session switch (02)  ·  Stack order (05)  ·  Rebase / restore (08)  ·  Settings (09)  ·  Agent stop / reopen / fresh approval (10)',
                style: TextStyle(
                    color: _muted,
                    fontSize: 12,
                    height: 1.5,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _linkedCard(String route, Widget card) {
    if (onOpen == null) return card;
    return Stack(fit: StackFit.expand, children: [
      card,
      Positioned.fill(
          child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: const Color(0x164FBFED),
          focusColor: const Color(0x304FBFED),
          onTap: () => onOpen!(route),
        ),
      )),
    ]);
  }

  Widget _step(_JourneyStep step) => _linkedCard(
      switch (step.number) {
        '01' => 'account',
        '02' => 'launcher',
        '03' => 'plan',
        '04' => 'checks',
        '05' => 'diffs',
        '06' || '07' => 'publish',
        _ => 'stacks',
      },
      _StepCard(step: step));

  Widget _wideFlowRow(List<_JourneyStep> steps, {required bool forward}) {
    return SizedBox(
      height: 320,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < steps.length; index++) ...[
            Expanded(child: _step(steps[index])),
            if (index != steps.length - 1)
              SizedBox(
                width: 56,
                child: Icon(forward ? Icons.arrow_forward : Icons.arrow_back,
                    size: 28, color: _accent),
              ),
          ],
        ],
      ),
    );
  }

  Widget _stepGrid(
          BuildContext context, List<_JourneyStep> steps, int columns) =>
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: steps.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent:
                columns == 2 && MediaQuery.textScalerOf(context).scale(12) <= 12
                    ? 252
                    : 320,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10),
        itemBuilder: (context, index) => _step(steps[index]),
      );

  Widget _recoveryGrid(int columns) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: _recoveries.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: 206,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10),
        itemBuilder: (context, index) => _linkedCard(
            const ['account', 'diffs', 'publish'][index],
            _RecoveryCard(route: _recoveries[index])),
      );
}

class _JourneyStep {
  const _JourneyStep(
      {required this.number,
      required this.category,
      required this.title,
      required this.description,
      required this.link});

  final String number;
  final String category;
  final String title;
  final String description;
  final String link;
}

class _RecoveryRoute {
  const _RecoveryRoute(
      {required this.title,
      required this.action,
      required this.detail,
      required this.color});

  final String title;
  final String action;
  final String detail;
  final Color color;
}

class _JourneyScope extends StatelessWidget {
  const _JourneyScope();

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
            color: const Color(0xFF1B1E20),
            border: Border.all(color: const Color(0xFF383F43)),
            borderRadius: BorderRadius.circular(8)),
        child: const Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _ScopeValue(label: 'REPO', value: 'Sample project / main'),
            _ScopeValue(label: 'SLICE', value: '#43'),
            _ScopeValue(
                label: 'SCOPE', value: '3 hunks / 2 files / 36 of 80 LOC'),
            _ScopeValue(label: 'BASE', value: '8f2c1a9'),
          ],
        ),
      );
}

class _ScopeValue extends StatelessWidget {
  const _ScopeValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$label  $value',
        child: RichText(
          text: TextSpan(
            style: const TextStyle(
                color: Color(0xFFF0F3F5),
                fontSize: 11,
                height: 1.4,
                fontWeight: FontWeight.w600),
            children: [
              TextSpan(
                  text: '$label  ',
                  style: const TextStyle(color: Color(0xFF4FBFED))),
              TextSpan(text: value),
            ],
          ),
        ),
      );
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.step});

  final _JourneyStep step;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 252),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: const Color(0xFF202325),
            border: Border.all(color: const Color(0xFF383F43)),
            borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                      color: Color(0xFF4FBFED), shape: BoxShape.circle),
                  child: Text(step.number,
                      style: const TextStyle(
                          color: Color(0xFF091F2B),
                          fontSize: 10,
                          fontWeight: FontWeight.w700))),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(step.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Color(0xFF4FBFED),
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .3))),
            ]),
            const SizedBox(height: 16),
            Text(step.title,
                style: const TextStyle(
                    color: Color(0xFFF0F3F5),
                    fontSize: 17,
                    height: 1.25,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(step.description,
                style: const TextStyle(
                    color: Color(0xFFB0BABF), fontSize: 12, height: 1.45)),
            const Spacer(),
            const SizedBox(height: 8),
            Text(step.link,
                style: const TextStyle(
                    color: Color(0xFF4FBFED),
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .2)),
          ],
        ),
      );
}

class _RecoveryCard extends StatelessWidget {
  const _RecoveryCard({required this.route});

  final _RecoveryRoute route;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: const Color(0xFF1B1E20),
            border: Border.all(color: const Color(0xFF383F43)),
            borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                    color: route.color,
                    borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 8),
            Expanded(
                child: Text(route.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFFF0F3F5),
                        fontSize: 12,
                        fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 5),
          Text(route.action,
              style: TextStyle(
                  color: route.color,
                  fontSize: 8,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .4)),
          const SizedBox(height: 8),
          Text(route.detail,
              style: const TextStyle(
                  color: Color(0xFFB0BABF), fontSize: 11, height: 1.4)),
        ]),
      );
}

class _FlowDirection extends StatelessWidget {
  const _FlowDirection({required this.label, required this.direction});

  final String label;
  final IconData direction;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(direction, color: const Color(0xFF4FBFED), size: 14),
        const SizedBox(width: 6),
        Text(label,
            style: const TextStyle(
                color: Color(0xFF4FBFED),
                fontSize: 10,
                fontWeight: FontWeight.w600)),
      ]);
}
