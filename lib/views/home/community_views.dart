import 'package:flutter/material.dart';

import '../../core/constants/escom.dart';
import '../../data/models/report.dart';
import '../reports/report_detail_view.dart';
import '../widgets/common.dart';
import '../widgets/publication_notice.dart';
import '../widgets/report_card.dart';
import '../recovery/recovery_hub_view.dart';

/// Solo recibe publicaciones públicas; nunca consulta el almacenamiento local.
/// Lista de hallazgos con su estado de carga. [onLoadMore] pide la siguiente
/// página al servidor cuando [hasMore] es verdadero.
class CommunityResults extends StatelessWidget {
  const CommunityResults({
    super.key,
    required this.reports,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onRefresh,
    this.searching = false,
    this.onClear,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });
  final List<Report> reports;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onRefresh;
  final bool searching;
  final VoidCallback? onClear;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;

  @override
  Widget build(BuildContext context) {
    final found = reports
        .where((r) => r.type == ReportType.found && r.isActive)
        .toList();
    if (loading && found.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (error != null && found.isEmpty) {
      return Card(
        child: EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'No pudimos consultar los hallazgos',
          message: error!,
          action: TextButton(
            onPressed: onRetry,
            child: const Text('Reintentar'),
          ),
        ),
      );
    }
    if (found.isEmpty) {
      return Card(
        child: EmptyState(
          icon: searching
              ? Icons.search_off_rounded
              : Icons.inventory_2_outlined,
          title: searching
              ? 'Sin hallazgos para esta búsqueda'
              : 'El próximo reencuentro empieza aquí',
          message: searching
              ? 'Prueba otra categoría, zona o nombre. Aún no hay publicaciones disponibles para mostrar.'
              : 'Aún no hay publicaciones de hallazgos disponibles. Cuando las haya, podrás consultarlas aquí.',
          action: searching && onClear != null
              ? TextButton(
                  onPressed: onClear,
                  child: const Text('Limpiar búsqueda'),
                )
              : TextButton(
                  onPressed: onRefresh,
                  child: const Text('Actualizar hallazgos'),
                ),
        ),
      );
    }
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Actualizar hallazgos'),
          ),
        ),
        for (final report in found)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ReportCard(
              report: report,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ReportDetailView(reportId: report.id),
                ),
              ),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (loadingMore)
          const Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          )
        else if (hasMore && onLoadMore != null)
          TextButton(
            onPressed: onLoadMore,
            child: const Text('Mostrar más hallazgos'),
          ),
      ],
    );
  }
}

class PublishView extends StatelessWidget {
  const PublishView({super.key, required this.onContinue});
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Publicar')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            ConstrainedContent(
              maxWidth: 640,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.volunteer_activism_outlined,
                        size: 38,
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Lo encontraste.\nAyuda a reencontrarlo.',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Este espacio es para objetos encontrados en ESCOM. Si perdiste algo, consulta Explorar.',
                  ),
                  const SizedBox(height: 24),
                  const Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: Icon(Icons.photo_camera_outlined),
                          title: Text('Describe el objeto'),
                          subtitle: Text(
                            'Agrega sus características y una foto opcional.',
                          ),
                        ),
                        Divider(height: 1, indent: 16, endIndent: 16),
                        ListTile(
                          leading: Icon(Icons.place_outlined),
                          title: Text('Ubica el hallazgo'),
                          subtitle: Text(
                            'Indica la zona y quién lo resguarda: Alumno o Prefectura.',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  const PublicationNotice(),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onContinue,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Preparar hallazgo'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatsView extends StatelessWidget {
  const ChatsView({super.key});
  @override
  Widget build(BuildContext context) => const RecoveryHubView();
}

class PendingActivityView extends StatelessWidget {
  const PendingActivityView({
    super.key,
    required this.title,
    required this.icon,
    required this.heading,
    required this.message,
  });
  final String title;
  final IconData icon;
  final String heading;
  final String message;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: _ScrollableEmpty(icon: icon, title: heading, message: message),
  );
}

class _ScrollableEmpty extends StatelessWidget {
  const _ScrollableEmpty({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title;
  final String message;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: ConstrainedContent(
        maxWidth: 600,
        child: EmptyState(icon: icon, title: title, message: message),
      ),
    ),
  );
}
