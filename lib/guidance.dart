import 'package:flutter/material.dart';

import 'core.dart';
import 'design.dart';

class Guidance extends StatelessWidget {
  const Guidance({
    super.key,
    required this.trip,
    required this.voice,
    required this.onRetry,
  });
  final Journey trip;
  final bool voice;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (icon, action) = switch (trip.turn) {
      'left' => (Icons.turn_left_rounded, '左转'),
      'right' => (Icons.turn_right_rounded, '右转'),
      'arrive' => (Icons.flag_rounded, '到达目的地'),
      _ => (Icons.straight_rounded, '直行'),
    };
    final road = trip.turn == 'arrive' || trip.road.isEmpty
        ? action
        : '$action进入${trip.road}';
    return Panel(
      color: deep,
      padding: const EdgeInsets.fromLTRB(14, 15, 16, 15),
      child: DefaultTextStyle(
        style: DefaultTextStyle.of(context).style
            .copyWith(color: Colors.white, fontSize: 16),
        child: Column(
          children: [
            if (trip.phase == Phase.guiding)
              Row(
                children: [
                  Icon(icon, size: 68, color: mint, semanticLabel: action),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          child: Text(
                            distanceLabel(trip.distance),
                            style: const TextStyle(
                              fontSize: 36,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          road,
                          style: const TextStyle(
                            fontSize: 22,
                            height: 1.18,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              )
            else
              Row(
                children: [
                  if (trip.phase == Phase.rerouting)
                    const CircularProgressIndicator(color: mint)
                  else
                    const Icon(
                      Icons.pause_circle_rounded,
                      color: mint,
                      size: 34,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      trip.reason,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (trip.phase == Phase.paused)
                    FilledButton(
                      onPressed: onRetry,
                      style: FilledButton.styleFrom(
                        backgroundColor: mint,
                        foregroundColor: deep,
                      ),
                      child: const Text('恢复'),
                    ),
                ],
              ),
            if (!voice && !trip.muted)
              const Padding(
                padding: EdgeInsets.only(top: 9),
                child: Text(
                  '语音不可用，仅图文引导',
                  style: TextStyle(color: Color(0xffffdf9c), fontSize: 14),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class NavBar extends StatelessWidget {
  const NavBar({
    super.key,
    required this.trip,
    required this.onMute,
    required this.onOverview,
    required this.onExit,
  });
  final Journey trip;
  final VoidCallback onMute, onOverview, onExit;
  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.all(13),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${minutes(trip.seconds)}  ·  ${distanceLabel(trip.meters)}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${arrivalTime(trip.seconds)} 到达',
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _action(
              context,
              trip.muted ? Icons.volume_off : Icons.volume_up,
              trip.muted ? '恢复语音' : '静音',
              onMute,
            ),
            const SizedBox(width: 7),
            _action(context, Icons.route_outlined, '全览', onOverview),
            const SizedBox(width: 7),
            _action(context, Icons.close_rounded, '结束', onExit, danger: true),
          ],
        ),
      ],
    ),
  );
  Widget _action(
    BuildContext context,
    IconData icon,
    String title,
    VoidCallback tap, {
    bool danger = false,
  }) {
    final color = Theme.of(context).colorScheme;
    return Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          backgroundColor: danger
              ? color.errorContainer
              : color.surfaceContainerLow,
          foregroundColor: danger ? color.onErrorContainer : color.onSurface,
        ),
        onPressed: tap,
        child: FittedBox(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 4),
              Text(title),
            ],
          ),
        ),
      ),
    );
  }
}
