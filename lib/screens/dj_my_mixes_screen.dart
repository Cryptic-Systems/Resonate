import 'package:flutter/material.dart';

import '../models/mix_project.dart';
import '../services/mix_project_repository.dart';
import 'dj_manual_mix_screen.dart';

/// Saved editable mix documents, separate from playlists and export history.
class DjMyMixesScreen extends StatefulWidget {
  const DjMyMixesScreen({super.key});

  @override
  State<DjMyMixesScreen> createState() => _DjMyMixesScreenState();
}

class _DjMyMixesScreenState extends State<DjMyMixesScreen> {
  final _repository = MixProjectRepository();
  late Future<List<MixProject>> _projects;

  @override
  void initState() {
    super.initState();
    _projects = _repository.listProjects();
  }

  void _reload() {
    setState(() => _projects = _repository.listProjects());
  }

  Future<void> _open(MixProject project) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DjManualMixScreen(project: project)),
    );
    if (mounted) _reload();
  }

  Future<void> _delete(MixProject project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete mix project?'),
        content: Text('“${project.name}” will be deleted. Your library tracks and saved playlists will not be changed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _repository.delete(project.id, expectedRevision: project.revision);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mix project deleted.')));
        _reload();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete this project: $error')));
        _reload();
      }
    }
  }

  String _date(DateTime value) {
    final local = value.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Mixes'),
        actions: [
          IconButton(
            tooltip: 'Refresh projects',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<MixProject>>(
        future: _projects,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Could not load saved mix projects.'),
                    const SizedBox(height: 10),
                    FilledButton(onPressed: _reload, child: const Text('Retry')),
                  ],
                ),
              ),
            );
          }
          final projects = snapshot.data ?? const <MixProject>[];
          if (projects.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.library_music_outlined, size: 42),
                    SizedBox(height: 12),
                    Text('No saved mixes yet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    SizedBox(height: 6),
                    Text('Create a Manual Mix and save it as a draft. You can return here to continue editing it.'),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: projects.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (context, index) {
              final project = projects[index];
              final tracks = project.tracks.length;
              return Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.graphic_eq_rounded)),
                  title: Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('$tracks track ${tracks == 1 ? 'occurrence' : 'occurrences'} • Updated ${_date(project.modifiedAt)} • Revision ${project.revision}'),
                  onTap: () => _open(project),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'delete') _delete(project);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'delete', child: Text('Delete project')),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
