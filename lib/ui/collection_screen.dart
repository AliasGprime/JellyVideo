import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Contenu d'une collection (ex. : tous les films d'une saga).
class CollectionScreen extends StatelessWidget {
  final VItem collection;
  const CollectionScreen({super.key, required this.collection});

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    return Scaffold(
      appBar: AppBar(title: Text(collection.name)),
      body: PagedGrid(
        alphabet: false,
        fetch: (s, l, _) =>
            client.collectionItems(collection.id, start: s, limit: l),
        emptyText: 'Cette collection est vide.',
      ),
    );
  }
}
