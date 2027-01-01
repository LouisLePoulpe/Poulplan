import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/repositories/category_repository.dart';
import 'package:poulplan/features/categories/presentation/categories_page.dart';
import 'package:poulplan/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('a sub-category is created in its category', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(
          locale: Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CategoriesPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<Map<String, (String?, int)>> all() async {
      final rows = await CategoryRepository(db).watchAll().first;
      final names = {for (final c in rows) c.id: c.name};
      return {for (final c in rows) c.name: (names[c.parentId], c.color)};
    }

    final family = (await tester.runAsync(all))!['Famille']!.$2;
    await tester.tap(find.byTooltip('Ajouter une sous-catégorie dans Famille'));
    await tester.pumpAndSettle();
    expect(find.text('Nouvelle sous-catégorie'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Jardin');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    // In it, of its colour, and right under it.
    expect((await tester.runAsync(all))!['Jardin'], ('Famille', family));
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(
      top('Famille') < top('Jardin') && top('Jardin') < top('Santé'),
      isTrue,
    );
    expect(
      tester.getTopLeft(find.text('Jardin')).dx,
      greaterThan(tester.getTopLeft(find.text('Famille')).dx),
    );
    expect(
      find.byTooltip('Ajouter une sous-catégorie dans Jardin'),
      findsNothing,
    );

    // One level only: what has some inside is not put in another.
    await tester.tap(find.text('Famille'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('reste une catégorie principale'),
      findsOneWidget,
    );
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    // Out of it.
    await tester.tap(find.text('Jardin'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aucune : catégorie principale').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(all))!['Jardin']!.$1, isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await db.close();
  });

  testWidgets('two categories cannot have the same name', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(
          locale: Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CategoriesPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nouvelle catégorie'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' travail ');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Cette catégorie existe déjà'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Jardin');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Jardin'), findsOneWidget);

    // Its own name is not taken.
    await tester.tap(find.text('Travail'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'TRAVAIL');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('TRAVAIL'), findsOneWidget);

    // Without an account, nothing is said about PoulPoints.
    await tester.tap(find.byTooltip('Supprimer').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('conservés'), findsOneWidget);
    expect(find.textContaining('PoulPoints'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await db.close();
  });
}
