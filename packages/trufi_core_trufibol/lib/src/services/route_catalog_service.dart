import '../models/data_snapshot.dart';
import '../models/trufibol_route.dart';
import '../parsers/routes_csv_parser.dart';
import 'resource_cache.dart';
import 'trufibol_api_client.dart';

class RouteCatalogService {
  RouteCatalogService(
    this.client, {
    RoutesCsvParser parser = const RoutesCsvParser(),
  }) : _parser = parser,
       _cache = ResourceCache(client.config.clock, 1);

  final TrufiBolApiClient client;
  final RoutesCsvParser _parser;
  final ResourceCache _cache;

  Future<DataSnapshot<List<TrufiBolRoute>>> getRoutes({bool refresh = false}) =>
      _cache.read(
        key: 'routes',
        ttl: client.config.cachePolicy.routes,
        refresh: refresh,
        fetch: () async =>
            _parser.parse(await client.get(TrufiBolEndpoint.routes, const {})),
      );

  void clearCache() => _cache.clear();
}
