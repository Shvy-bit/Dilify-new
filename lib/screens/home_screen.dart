import 'package:material_ui/material_ui.dart';

import '../models/dilify_models.dart';
import '../state/app_state_store.dart';
import '../theme/app_colors.dart';
import '../widgets/dilify_logo.dart';
import 'login_screen.dart';
import 'scanner_live_screen.dart';

class _CategoryItem {
  final String name;
  final IconData icon;

  const _CategoryItem({required this.name, required this.icon});
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _navIndex = 0;
  String _selectedCategory = 'Todos';

  final List<_CategoryItem> _categories = const [
    _CategoryItem(name: 'Cocina', icon: Icons.microwave_rounded),
    _CategoryItem(name: 'Limpieza', icon: Icons.local_laundry_service_rounded),
    _CategoryItem(name: 'Tecnología', icon: Icons.print_rounded),
    _CategoryItem(name: 'Hogar', icon: Icons.thermostat_rounded),
  ];

  void _openLiveScanner({
    RecognizedElectricalDevice? preselectedDevice,
    DeviceTaskOption? directTask,
    String? guideId,
  }) {
    if (guideId != null) {
      AppStateStore.instance.touchGuideUsage(guideId);
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ScannerLiveScreen(
          preselectedDevice: preselectedDevice,
          directTask: directTask,
        ),
      ),
    );
  }

  void _openDirectSavedGuide(SavedOfflineGuide guide) {
    final device = RecognizedElectricalDevice(
      id: 'saved_${guide.id}',
      name: guide.deviceName,
      category: guide.category,
      confidence: 0.99,
      normalizedBounds: const Rect.fromLTWH(0.16, 0.14, 0.68, 0.56),
      suggestedTasks: [guide.task],
    );
    _openLiveScanner(
      preselectedDevice: device,
      directTask: guide.task,
      guideId: guide.id,
    );
  }

  void _showOfflineGuidesSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => AnimatedBuilder(
        animation: AppStateStore.instance,
        builder: (_, _) {
          final orderedGuides = AppStateStore.instance.orderedOfflineGuides;
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.successSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.offline_pin_rounded,
                        color: AppColors.success,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Guías guardadas sin internet',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            orderedGuides.isEmpty
                                ? 'No hay guías guardadas en esta cuenta'
                                : '${orderedGuides.length} guías ordenadas por uso reciente • Acceso directo',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (orderedGuides.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.folder_off_outlined,
                          size: 42,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Aún no tienes guías guardadas offline',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Escanea un dispositivo, completa una tarea y presiona "Guardar instrucciones sin internet" para verla aquí.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _openLiveScanner();
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.electricBlue,
                          ),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text('Escanear dispositivo'),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: orderedGuides.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final guide = orderedGuides[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: AppColors.border),
                          ),
                          leading: CircleAvatar(
                            backgroundColor: AppColors.electricBlueSoft,
                            child: Icon(
                              guide.iconData,
                              color: AppColors.electricBlue,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            '#${index + 1} • ${guide.deviceName}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            'Tarea: ${guide.task.title} • ${guide.category}',
                            style:
                                const TextStyle(color: AppColors.textSecondary),
                          ),
                          trailing: const Icon(
                            Icons.play_circle_fill_rounded,
                            color: AppColors.electricBlue,
                            size: 28,
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _openDirectSavedGuide(guide);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showProfileSheet() {
    final user = AppStateStore.instance.currentUser;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              user?.displayName ?? 'Cuenta Go-dili',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              user?.email.isNotEmpty == true
                  ? user!.email
                  : 'Cuenta local activa',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  user?.isGoogleLinked == true
                      ? Icons.verified_rounded
                      : Icons.link_off_rounded,
                  size: 18,
                  color: user?.isGoogleLinked == true
                      ? AppColors.success
                      : AppColors.textMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  user?.isGoogleLinked == true
                      ? 'Vinculada a cuenta de Google'
                      : 'Sin vincular a Google',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (user?.isGoogleLinked != true)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await AppStateStore.instance.linkGoogleAccount();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
                  label: const Text('Vincular ahora con Google'),
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.danger,
                ),
                onPressed: () async {
                  final rootNavigator = Navigator.of(context);
                  await AppStateStore.instance.signOut();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  rootNavigator.pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                    (_) => false,
                  );
                },
                child: const Text('Cerrar sesión'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onBottomNavTap(int index) {
    setState(() => _navIndex = index);
    if (index == 1) {
      _openLiveScanner();
      setState(() => _navIndex = 0);
    } else if (index == 2) {
      _showOfflineGuidesSheet();
      setState(() => _navIndex = 0);
    } else if (index == 3) {
      _showProfileSheet();
      setState(() => _navIndex = 0);
    }
  }

  Widget _buildEmptyRecentAndOfflineState() {
    final isFiltered = _selectedCategory != 'Todos';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: AppColors.electricBlueSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.devices_other_rounded,
              color: AppColors.electricBlue,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            isFiltered
                ? 'Sin dispositivos en "$_selectedCategory"'
                : 'No hay dispositivos recientes ni guías offline',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Aún no has guardado guías offline en esta categoría para tu cuenta. Prueba viendo todas las categorías o escanea un equipo nuevo.'
                : 'Tu cuenta aún no tiene dispositivos recientes ni guías guardadas sin internet. Escanea un aparato eléctrico y guarda su guía al terminar.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppColors.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          if (isFiltered)
            OutlinedButton(
              onPressed: () => setState(() => _selectedCategory = 'Todos'),
              child: const Text('Mostrar todas las categorías'),
            )
          else
            FilledButton.icon(
              onPressed: () => _openLiveScanner(),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.electricBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
              label: const Text(
                'Escanear primer dispositivo',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppStateStore.instance,
      builder: (context, _) {
        final user = AppStateStore.instance.currentUser;
        final greetingName = user?.firstName ?? 'Usuario';
        final orderedGuides = AppStateStore.instance.orderedOfflineGuides;
        final isLoading = AppStateStore.instance.isLoadingGuides;

        final filteredGuides = _selectedCategory == 'Todos'
            ? orderedGuides
            : orderedGuides
                .where((g) => g.category == _selectedCategory)
                .toList();

        return Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          DilifyLogo(size: 38),
                          SizedBox(width: 10),
                          Text(
                            'Go-dili',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: orderedGuides.isEmpty
                              ? AppColors.electricBlueSoft
                              : AppColors.successSoft,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              orderedGuides.isEmpty
                                  ? Icons.cloud_sync_rounded
                                  : Icons.offline_bolt_rounded,
                              size: 16,
                              color: orderedGuides.isEmpty
                                  ? AppColors.electricBlue
                                  : AppColors.success,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              orderedGuides.isEmpty
                                  ? '0 guías offline'
                                  : 'Offline listo',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: orderedGuides.isEmpty
                                    ? AppColors.electricBlue
                                    : AppColors.success,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Hola, $greetingName 👋',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '¿Qué dispositivo necesitas utilizar?',
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.7,
                      height: 1.18,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _openLiveScanner(),
                      borderRadius: BorderRadius.circular(26),
                      child: Ink(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppColors.electricBlue,
                              AppColors.electricBlueDark,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(26),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppColors.electricBlue.withValues(alpha: 0.32),
                              blurRadius: 22,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: const Icon(
                                Icons.qr_code_scanner_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 16),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Escanear dispositivo',
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Cámara en vivo con IA para detectar dispositivos eléctricos',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.white70,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.arrow_forward_rounded,
                                color: AppColors.electricBlue,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Categorías',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (_selectedCategory != 'Todos')
                        GestureDetector(
                          onTap: () =>
                              setState(() => _selectedCategory = 'Todos'),
                          child: const Text(
                            'Ver todas',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.electricBlue,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: _categories.map((cat) {
                      final isSelected = _selectedCategory == cat.name;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedCategory =
                                    isSelected ? 'Todos' : cat.name;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.electricBlue
                                    : AppColors.surface,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.electricBlue
                                      : AppColors.border,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    cat.icon,
                                    color: isSelected
                                        ? Colors.white
                                        : AppColors.electricBlue,
                                    size: 24,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    cat.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 26),
                  InkWell(
                    onTap: _showOfflineGuidesSheet,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.electricBlueSoft,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppColors.electricBlue.withValues(alpha: 0.18),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.menu_book_rounded,
                              color: AppColors.electricBlue,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Guías guardadas sin internet',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  orderedGuides.isEmpty
                                      ? 'Sin guías guardadas todavía en tu cuenta'
                                      : '${orderedGuides.length} manuales interactivos guardados en tu cuenta',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.electricBlue,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  const Text(
                    'Dispositivos recientes y guías offline',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (isLoading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(
                          color: AppColors.electricBlue,
                        ),
                      ),
                    )
                  else if (filteredGuides.isEmpty)
                    _buildEmptyRecentAndOfflineState()
                  else
                    ...filteredGuides.asMap().entries.map((entry) {
                      final rank = entry.key + 1;
                      final guide = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          onTap: () => _openDirectSavedGuide(guide),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: AppColors.background,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    guide.iconData,
                                    color: AppColors.electricBlue,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '#$rank • ${guide.deviceName}',
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${guide.task.title} • ${guide.category}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.electricBlueSoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text(
                                    'Directo',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.electricBlue,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _navIndex,
            onDestinationSelected: _onBottomNavTap,
            backgroundColor: AppColors.surface,
            indicatorColor: AppColors.electricBlueSoft,
            elevation: 3,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon:
                    Icon(Icons.home_rounded, color: AppColors.electricBlue),
                label: 'Inicio',
              ),
              NavigationDestination(
                icon: Icon(Icons.qr_code_scanner_outlined),
                selectedIcon: Icon(
                  Icons.qr_code_scanner_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Escáner',
              ),
              NavigationDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(
                  Icons.menu_book_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Guías',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(
                  Icons.person_rounded,
                  color: AppColors.electricBlue,
                ),
                label: 'Perfil',
              ),
            ],
          ),
        );
      },
    );
  }
}