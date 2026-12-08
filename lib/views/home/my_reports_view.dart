import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/escom.dart';
import '../../data/models/report.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/reports_viewmodel.dart';
import '../reports/report_detail_view.dart';
import '../widgets/common.dart';
import '../widgets/report_card.dart';

class MyReportsView extends StatelessWidget {
  const MyReportsView({super.key, required this.onNewReport});
  final VoidCallback onNewReport;
  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ReportsViewModel>();
    final uid = context.watch<AuthViewModel>().user?.id;
    final mine = uid == null ? const <Report>[] : vm.mine(uid);
    // Prefectura es un estado final aunque siga activa unos días en Explorar.
    final tabs = <(String, bool Function(Report))>[
      (ReportStatus.active.label, (r) => r.isActive && !r.inPrefecture),
      ('En Prefectura', (r) => r.isActive && r.inPrefecture),
      (ReportStatus.withdrawn.label, (r) => r.status == ReportStatus.withdrawn),
      (ReportStatus.returned.label, (r) => r.status == ReportStatus.returned),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Mis hallazgos'),
          actions: [
            IconButton(
              tooltip: 'Actualizar mis hallazgos',
              onPressed: vm.loading ? null : vm.load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              for (final (label, test) in tabs)
                Tab(text: '$label (${mine.where(test).length})'),
            ],
          ),
        ),
        body: vm.loading && mine.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : vm.error != null
            ? SingleChildScrollView(
                child: EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'No pudimos consultar tus hallazgos',
                  message: vm.error!,
                  action: TextButton(
                    onPressed: vm.load,
                    child: const Text('Reintentar'),
                  ),
                ),
              )
            : TabBarView(
                children: [
                  for (final (i, (_, test)) in tabs.indexed)
                    Builder(
                      builder: (context) {
                        final items = mine.where(test).toList();
                        if (items.isEmpty) {
                          return SingleChildScrollView(
                            child: EmptyState(
                              icon: Icons.inventory_2_outlined,
                              title: i == 0
                                  ? 'No tienes hallazgos publicados'
                                  : 'Sin publicaciones en este estado',
                              message:
                                  'Tus publicaciones confirmadas aparecerán aquí. Los registros locales anteriores no se publican automáticamente.',
                              action: i == 0
                                  ? FilledButton.tonalIcon(
                                      onPressed: onNewReport,
                                      icon: const Icon(Icons.add_rounded),
                                      label: const Text('Publicar hallazgo'),
                                    )
                                  : null,
                            ),
                          );
                        }
                        return RefreshIndicator(
                          onRefresh: vm.load,
                          child: ReportList(
                            reports: items,
                            padding: const EdgeInsets.all(16),
                            onTap: (r) => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    ReportDetailView(reportId: r.id),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
      ),
    );
  }
}
