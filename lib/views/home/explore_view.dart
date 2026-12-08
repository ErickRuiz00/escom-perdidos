import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/constants/escom.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/report_filter.dart';
import '../../viewmodels/reports_viewmodel.dart';
import '../widgets/common.dart';
import '../widgets/filter_sheet.dart';
import 'community_views.dart';

class ExploreView extends StatefulWidget {
  const ExploreView({super.key, required this.searchController});
  final TextEditingController searchController;
  @override
  State<ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<ExploreView> {
  ReportFilter _filter = const ReportFilter();
  final _debouncer = Debouncer();
  int? _session;

  @override
  void initState() {
    super.initState();
    widget.searchController.addListener(_queryChanged);
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_queryChanged);
    _debouncer.dispose();
    super.dispose();
  }

  /// La búsqueda se consulta al dejar de escribir.
  void _queryChanged() => _debouncer(_search);

  /// La búsqueda vigente: filtros de esta pantalla más el texto escrito.
  ReportFilter get _current =>
      _filter.copyWith(query: widget.searchController.text);

  void _search() {
    if (mounted) context.read<ReportsViewModel>().search(_current);
  }

  void _setFilter(ReportFilter filter) {
    setState(() => _filter = filter);
    _search();
  }

  Future<void> _filters() async {
    final result = await showFilterSheet(context, _filter);
    if (result != null && mounted) _setFilter(result);
  }

  bool _nearEnd(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 400) {
      context.read<ReportsViewModel>().loadMoreCatalog();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vm = context.watch<ReportsViewModel>();
    // Al cambiar de sesión el catálogo vuelve al filtro por defecto: se
    // vuelve a pedir la búsqueda que muestra esta pantalla.
    if (_session != vm.sessionRevision) {
      _session = vm.sessionRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Explorar')),
      body: SafeArea(
        top: false,
        child: NotificationListener<ScrollNotification>(
          onNotification: _nearEnd,
          child: ListView(
            key: const PageStorageKey('explore-scroll'),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              ConstrainedContent(
                maxWidth: 880,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Tu objeto puede estar más cerca.',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Busca entre los hallazgos de la comunidad por nombre, categoría o zona del campus.',
                    ),
                    const SizedBox(height: 24),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: widget.searchController,
                      builder: (context, value, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            key: const Key('explore-search'),
                            controller: widget.searchController,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) =>
                                FocusScope.of(context).unfocus(),
                            decoration: InputDecoration(
                              hintText: 'Buscar un objeto encontrado',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: value.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Borrar búsqueda',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: widget.searchController.clear,
                                    ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ActionChip(
                                avatar: const Icon(
                                  Icons.tune_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  _filter.activeCount == 0
                                      ? 'Filtros y orden'
                                      : 'Filtros (${_filter.activeCount})',
                                ),
                                onPressed: _filters,
                              ),
                              if (_filter.category != null)
                                InputChip(
                                  label: Text(_filter.category!.label),
                                  onDeleted: () => _setFilter(
                                    _filter.copyWith(category: () => null),
                                  ),
                                ),
                              if (_filter.location != null)
                                InputChip(
                                  label: Text(_filter.location!),
                                  onDeleted: () => _setFilter(
                                    _filter.copyWith(location: () => null),
                                  ),
                                ),
                              if (_filter.foundFrom != null ||
                                  _filter.foundTo != null)
                                InputChip(
                                  label: const Text('Fecha del hallazgo'),
                                  onDeleted: () => _setFilter(
                                    _filter.copyWith(
                                      foundFrom: () => null,
                                      foundTo: () => null,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ChoiceChip(
                                  label: const Text('Todas las categorías'),
                                  selected: _filter.category == null,
                                  onSelected: (_) => _setFilter(
                                    _filter.copyWith(category: () => null),
                                  ),
                                ),
                                for (final category in ItemCategory.values) ...[
                                  const SizedBox(width: 8),
                                  ChoiceChip(
                                    label: Text(category.label),
                                    avatar: Icon(category.icon, size: 18),
                                    selected: _filter.category == category,
                                    onSelected: (selected) => _setFilter(
                                      _filter.copyWith(
                                        category: () =>
                                            selected ? category : null,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 24),
                          CommunityResults(
                            reports: vm.catalog,
                            loading: vm.catalogLoading,
                            error: vm.catalogError,
                            onRetry: () =>
                                vm.search(vm.catalogFilter, force: true),
                            onRefresh: vm.load,
                            hasMore: vm.catalogHasMore,
                            loadingMore: vm.catalogLoadingMore,
                            onLoadMore: vm.loadMoreCatalog,
                            searching:
                                value.text.trim().isNotEmpty ||
                                _filter.activeCount > 0,
                            onClear: () {
                              widget.searchController.clear();
                              _setFilter(const ReportFilter());
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
