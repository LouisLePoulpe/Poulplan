import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/features/categories/presentation/categories_page.dart';
import 'package:poulplan/l10n/generated/app_localizations.dart';

void main() {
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
