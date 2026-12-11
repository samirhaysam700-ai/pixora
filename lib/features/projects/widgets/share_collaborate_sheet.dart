import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/account_cloud_widgets.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/project_model.dart';
import '../providers/projects_provider.dart';
import '../services/collaboration_service.dart';
import '../services/project_share_service.dart';

/// Opens warda editor's unified Share & Real-Time Collaboration Sheet:
/// 1. Search registered warda editor users by Name or Email & send live invite
/// 2. View/manage live collaborators editing the same design in real time
/// 3. Export & share offline lossless `.warda` file bundle
Future<void> showShareCollaborateSheet(
  BuildContext context,
  WidgetRef ref,
  ProjectModel project,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ShareCollaborateSheet(project: project),
  );
}

class _ShareCollaborateSheet extends ConsumerStatefulWidget {
  final ProjectModel project;

  const _ShareCollaborateSheet({required this.project});

  @override
  ConsumerState<_ShareCollaborateSheet> createState() =>
      _ShareCollaborateSheetState();
}

class _ShareCollaborateSheetState
    extends ConsumerState<_ShareCollaborateSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<WardaUserProfile> _results = [];
  bool _searching = false;
  final Set<String> _invitingUids = {};
  final Set<String> _invitedUids = {};
  int _searchSeq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    final seq = ++_searchSeq;
    if (trimmed.length < 2) {
      if (mounted) {
        setState(() {
          _results = [];
          _searching = false;
        });
      }
      return;
    }
    final uid = ref.read(authProvider).uid;
    if (uid == null) return;
    if (mounted) setState(() => _searching = true);
    final users = await CollaborationService.searchUsers(
      query: trimmed,
      excludeUid: uid,
    );
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _results = users;
      _searching = false;
    });
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    if (val.trim().length < 2) {
      _searchSeq++;
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    setState(() {});
    _debounce = Timer(const Duration(milliseconds: 280), () => _runSearch(val));
  }

  Future<void> _invite(WardaUserProfile invitee) async {
    final auth = ref.read(authProvider);
    final isAr = AppStrings.of(context).isAr;
    if (auth.uid == null) return;

    setState(() => _invitingUids.add(invitee.uid));
    try {
      final sender = WardaUserProfile(
        uid: auth.uid!,
        displayName: auth.displayName,
        email: auth.email,
        photoUrl: auth.photoUrl,
      );
      await CollaborationService.inviteUserToProject(
        sender: sender,
        invitee: invitee,
        project: widget.project,
      );
      if (!mounted) return;
      setState(() {
        _invitingUids.remove(invitee.uid);
        _invitedUids.add(invitee.uid);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تم إرسال دعوة التعديل المشترك إلى ${invitee.displayName} ✓'
                : 'Collaboration invite sent to ${invitee.displayName} ✓',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _invitingUids.remove(invitee.uid));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isAr ? 'تعذّر إرسال الدعوة: $e' : 'Invite failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = ref.watch(authProvider);
    final collab = ref.watch(collaborationProvider);
    final sharedSummary = collab.sharedById(widget.project.id);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 40, 10, 10),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          decoration: BoxDecoration(
            color: AppColors.cardSurface(isDark),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: AppColors.borderSubtle(isDark)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                // Signature Royal Violet Header
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: AppColors.canvaHeaderGradient,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.group_add_rounded,
                          color: Colors.white, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isAr
                                  ? 'مشاركة والتعديل المشترك المباشر'
                                  : 'Share & Live Collaboration',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 14.5,
                              ),
                            ),
                            Text(
                              widget.project.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded,
                            color: Colors.white, size: 20),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Section 1: Real-time Collaboration Invite
                if (!auth.isSignedIn)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.borderSubtle(isDark)),
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.cloud_done_rounded,
                            color: AppColors.primaryViolet, size: 32),
                        const SizedBox(height: 8),
                        Text(
                          isAr
                              ? 'سجّل دخولك لدعوة أصدقائك والتعديل معاً على نفس التصميم لحظياً!'
                              : 'Sign in to invite friends and edit this design together live!',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            showAccountCloudSheet(context);
                          },
                          style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primaryViolet),
                          icon: const Icon(Icons.login_rounded, size: 18),
                          label: Text(isAr ? 'تسجيل الدخول الآن' : 'Sign In'),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Text(
                    isAr
                        ? 'دعوة مستخدم بالاسم أو البريد (أي تعديل يظهر عندكما فورًا)'
                        : 'Invite by name or email (live two-way editing)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: isAr
                          ? 'ابحث باسم المستخدم أو بريده الإلكتروني...'
                          : 'Search user by name or email...',
                      prefixIcon: const Icon(Icons.search_rounded,
                          color: AppColors.primaryViolet),
                      suffixIcon: _searching
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : (_searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded,
                                      size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    _runSearch('');
                                  },
                                )
                              : null),
                      filled: true,
                      fillColor: AppColors.chipFill(isDark),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Search results list (privacy-first: only shown when actively searching >= 2 chars)
                  if (_searchCtrl.text.trim().length < 2)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        isAr
                            ? 'اكتب اسم المستخدم أو بريده الإلكتروني (حرفين على الأقل) ليظهر لك وتتمكن من دعوته.'
                            : 'Type a user name or email (at least 2 characters) to search and invite.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                    )
                  else if (_results.isEmpty && !_searching)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        isAr
                            ? 'لا يوجد مستخدم مطابق لهذا البحث — تأكد من الاسم أو البريد أو اطلب من صديقك تسجيل الدخول أولاً.'
                            : 'No matching users found — check the name/email or ask your friend to sign in once.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                    )
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, i) {
                          final u = _results[i];
                          final alreadyMember =
                              sharedSummary?.memberUids.contains(u.uid) ?? false;
                          final isInviting = _invitingUids.contains(u.uid);
                          final isInvited = _invitedUids.contains(u.uid);

                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppColors.chipFill(isDark),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: AppColors.primaryViolet
                                      .withValues(alpha: 0.16),
                                  backgroundImage: (u.photoUrl != null &&
                                          u.photoUrl!.isNotEmpty)
                                      ? NetworkImage(u.photoUrl!)
                                      : null,
                                  child: (u.photoUrl == null ||
                                          u.photoUrl!.isEmpty)
                                      ? Text(
                                          u.displayName.isNotEmpty
                                              ? u.displayName[0].toUpperCase()
                                              : 'W',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.primaryViolet,
                                          ),
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        u.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13),
                                      ),
                                      Text(
                                        u.email,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textMuted(isDark),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (alreadyMember)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: AppColors.success
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      isAr ? 'مشارك ✓' : 'Member ✓',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.success,
                                      ),
                                    ),
                                  )
                                else if (isInvited)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: AppColors.primaryViolet
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      isAr ? 'تمت الدعوة ✓' : 'Invited ✓',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryViolet,
                                      ),
                                    ),
                                  )
                                else
                                  FilledButton(
                                    onPressed:
                                        isInviting ? null : () => _invite(u),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.primaryViolet,
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12),
                                    ),
                                    child: isInviting
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : Text(
                                            isAr ? 'دعوة' : 'Invite',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 12),
                                          ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                  // Active Collaborators Section
                  if (sharedSummary != null &&
                      sharedSummary.members.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      isAr
                          ? 'المشاركون في التصميم (${sharedSummary.members.length})'
                          : 'Active Collaborators (${sharedSummary.members.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final m in sharedSummary.members)
                          Chip(
                            avatar: const Icon(Icons.person_rounded,
                                size: 15, color: AppColors.primaryViolet),
                            label: Text(
                              m.uid == sharedSummary.ownerUid
                                  ? '${m.displayName} (${isAr ? "المالك" : "Owner"})'
                                  : m.displayName,
                              style: const TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                            deleteIcon: (auth.uid == sharedSummary.ownerUid &&
                                        m.uid != sharedSummary.ownerUid) ||
                                    (m.uid == auth.uid &&
                                        m.uid != sharedSummary.ownerUid)
                                ? const Icon(Icons.close_rounded, size: 15)
                                : null,
                            onDeleted: (auth.uid == sharedSummary.ownerUid &&
                                        m.uid != sharedSummary.ownerUid) ||
                                    (m.uid == auth.uid &&
                                        m.uid != sharedSummary.ownerUid)
                                ? () async {
                                    await CollaborationService
                                        .removeMemberOrLeave(
                                      sharedProjectId: sharedSummary.id,
                                      targetUid: m.uid,
                                    );
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ],
                ],

                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 12),

                // Section 2: Lossless .warda file export
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      ProjectShareService.exportAndShareProject(
                        context,
                        ref,
                        widget.project,
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryViolet,
                      side: BorderSide(
                        color: AppColors.primaryViolet.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.folder_zip_outlined, size: 18),
                    label: Text(
                      isAr
                          ? 'تصدير كملف مشروع (.warda) بالجودة الأصلية'
                          : 'Export Full-Quality File (.warda)',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Live Incoming Collaboration Invites Banner (auto-shows on Home & Projects!).
class CollaborationInvitesBanner extends ConsumerStatefulWidget {
  const CollaborationInvitesBanner({super.key});

  @override
  ConsumerState<CollaborationInvitesBanner> createState() =>
      _CollaborationInvitesBannerState();
}

class _CollaborationInvitesBannerState
    extends ConsumerState<CollaborationInvitesBanner> {
  final Set<String> _busyIds = {};

  Future<void> _accept(ProjectInviteModel invite) async {
    final auth = ref.read(authProvider);
    final isAr = AppStrings.of(context).isAr;
    if (auth.uid == null) return;
    setState(() => _busyIds.add(invite.id));
    try {
      final me = WardaUserProfile(
        uid: auth.uid!,
        displayName: auth.displayName,
        email: auth.email,
        photoUrl: auth.photoUrl,
      );
      final proj = await CollaborationService.acceptInvite(
        invite: invite,
        me: me,
      );
      if (!mounted) return;
      if (proj != null) {
        await ref
            .read(projectsProvider.notifier)
            .upsert(proj, activeInEditor: true, syncToCloud: false);
        if (!mounted) return;
        ref.read(editorProvider.notifier).openProject(proj);
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr ? 'لم يعد هذا التصميم متاحاً.' : 'Project is no longer available.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(invite.id));
    }
  }

  Future<void> _decline(ProjectInviteModel invite) async {
    final uid = ref.read(authProvider).uid;
    if (uid == null) return;
    setState(() => _busyIds.add(invite.id));
    try {
      await CollaborationService.declineInvite(invite: invite, myUid: uid);
    } finally {
      if (mounted) setState(() => _busyIds.remove(invite.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final invites = ref.watch(collaborationProvider).incomingInvites;
    if (invites.isEmpty) return const SizedBox.shrink();

    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      child: Column(
        children: [
          for (final inv in invites)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.primaryViolet
                    .withValues(alpha: isDark ? 0.18 : 0.09),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.primaryViolet.withValues(alpha: 0.42),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.group_add_rounded,
                        color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isAr
                              ? 'دعوة تصميم مشترك من ${inv.fromName}'
                              : 'Collab invite from ${inv.fromName}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 12.5,
                          ),
                        ),
                        Text(
                          inv.projectName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted(isDark),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_busyIds.contains(inv.id))
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: isAr ? 'رفض' : 'Decline',
                      onPressed: () => _decline(inv),
                      icon: const Icon(Icons.close_rounded,
                          size: 19, color: Colors.redAccent),
                    ),
                    FilledButton(
                      onPressed: () => _accept(inv),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryViolet,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: Text(
                        isAr ? 'قبول' : 'Accept',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
