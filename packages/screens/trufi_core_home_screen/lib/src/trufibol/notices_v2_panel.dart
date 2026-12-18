import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';
import 'trufibol_status.dart';

String trufiBolNoticeDate(BuildContext context, DateTime date) =>
    DateFormat.yMd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(date.toUtc().subtract(const Duration(hours: 4)));

class TrufiBolNoticesV2Panel extends StatelessWidget {
  const TrufiBolNoticesV2Panel({
    super.key,
    required this.state,
    required this.onRefresh,
    required this.now,
    this.referencePoint = false,
    this.locationUnavailable = false,
  });
  final TrufiBolLoadState<NoticesV2Response> state;
  final VoidCallback? onRefresh;
  final DateTime now;
  final bool referencePoint;
  final bool locationUnavailable;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final notices = state.snapshot?.data.notices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrufiBolStatus(state: state, onRefresh: onRefresh, notices: true),
        if (referencePoint) Text(l10n.trufiBolNoticesReferencePoint),
        if (locationUnavailable) Text(l10n.trufiBolLocationUnavailable),
        if (state.snapshot?.data.municipio case final municipio?)
          Text(municipio.name),
        if (notices != null && notices.isEmpty) Text(l10n.trufiBolNoNotices),
        if (notices != null)
          for (final notice in notices)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      notice.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(switch (notice.kind) {
                      'bloqueo' => l10n.trufiBolNoticeBlock,
                      'desvio' => l10n.trufiBolNoticeDetour,
                      'feria' => l10n.trufiBolNoticeMarket,
                      'obra' => l10n.trufiBolNoticeWorks,
                      'evento' => l10n.trufiBolNoticeEvent,
                      'otro' => l10n.trufiBolNoticeOther,
                      _ => notice.kind,
                    }),
                    Text(
                      now.isBefore(notice.validFrom)
                          ? l10n.trufiBolUpcoming
                          : notice.validTo != null &&
                                !now.isBefore(
                                  notice.validTo!.add(const Duration(days: 1)),
                                )
                          ? l10n.trufiBolExpired
                          : l10n.trufiBolActive,
                    ),
                    if (notice.place != null) Text(notice.place!),
                    if (notice.text != null) Text(notice.text!),
                    Text(notice.authority),
                    Text(
                      l10n.trufiBolValidFrom(
                        trufiBolNoticeDate(context, notice.validFrom),
                      ),
                    ),
                    Text(
                      notice.validTo == null
                          ? l10n.trufiBolOpenEnded
                          : l10n.trufiBolValidTo(
                              trufiBolNoticeDate(context, notice.validTo!),
                            ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
