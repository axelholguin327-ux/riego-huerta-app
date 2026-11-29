// Huerta Manzanos · App móvil del Sistema IoT de riego para huertas de manzana.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'router.dart';
import 'services/notifications.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es_MX');
  await AlarmNotifier.instance.init();
  runApp(const ProviderScope(child: HuertaApp()));
}

class HuertaApp extends ConsumerWidget {
  const HuertaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Huerta Manzanos',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      routerConfig: ref.watch(routerProvider),
      locale: const Locale('es', 'MX'),
      supportedLocales: const [Locale('es', 'MX')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // En pantallas anchas (laptop en la feria) la app se ve como celular, centrada.
      builder: (context, child) => LayoutBuilder(
        builder: (context, c) => c.maxWidth <= 600
            ? child!
            : ColoredBox(
                color: const Color(0xFFDDE5DC),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Material(elevation: 8, child: child),
                  ),
                ),
              ),
      ),
    );
  }
}
