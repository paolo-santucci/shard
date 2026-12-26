// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter/material.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart';

import 'cached_article_image.dart';
import 'l10n/generated/app_localizations.dart';

/// Slides of one post or story, changed only by the user. Videos show their
/// poster and open the player on request; nothing plays by itself.
class SocialMediaView extends StatefulWidget {
  const SocialMediaView({super.key, required this.media, required this.onPlay});
  final List<SocialMedia> media;
  final void Function(SocialMedia video) onPlay;

  @override
  State<SocialMediaView> createState() => _SocialMediaViewState();
}

class _SocialMediaViewState extends State<SocialMediaView> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.media.isEmpty) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context)!;
    // A refresh can shorten the list while a later slide is shown.
    final index = _index.clamp(0, widget.media.length - 1);
    final media = widget.media[index];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slide(media, labels),
        if (widget.media.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: labels.previousMedia,
                onPressed: index == 0
                    ? null
                    : () => setState(() => _index = index - 1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${index + 1}/${widget.media.length}'),
              IconButton(
                tooltip: labels.nextMedia,
                onPressed: index == widget.media.length - 1
                    ? null
                    : () => setState(() => _index = index + 1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  Widget _slide(SocialMedia media, AppLocalizations labels) {
    final video = media.kind == SocialMediaKind.video;
    final picture = video ? media.poster : media.url;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (picture != null)
          ConstrainedBox(
            // Keep the slide controls and the caption in sight.
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.55,
            ),
            child: CachedArticleImage(
              key: ValueKey(picture),
              uri: picture,
              alt: labels.socialImageUnavailable,
            ),
          ),
        if (media.url == null)
          Text(labels.socialMediaWithheld)
        else if (video)
          TextButton.icon(
            onPressed: () => widget.onPlay(media),
            icon: const Icon(Icons.play_arrow),
            label: Text(labels.playVideo),
          ),
      ],
    );
  }
}

/// Manual story reader for the connected account. Entries disappear when they
/// expire and are never written to the database.
class SocialStoriesView extends StatefulWidget {
  const SocialStoriesView({
    super.key,
    required this.stories,
    required this.onPlay,
  });
  final List<InstagramStory> stories;
  final void Function(InstagramStory story) onPlay;

  @override
  State<SocialStoriesView> createState() => _SocialStoriesViewState();
}

class _SocialStoriesViewState extends State<SocialStoriesView> {
  String? _current;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final stories = widget.stories;
    if (stories.isEmpty) return Center(child: Text(labels.storiesEmpty));
    // Follow the story, not its position: earlier ones expire while reading.
    final found = stories.indexWhere((story) => story.id == _current);
    final index = found < 0 ? 0 : found;
    final story = stories[index];
    final expiry = story.expiresAt.toLocal();
    final format = MaterialLocalizations.of(context);
    void show(int next) => setState(() => _current = stories[next].id);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          '@${story.username}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          labels.storyExpires(
            '${format.formatShortDate(expiry)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(expiry))}',
          ),
        ),
        const SizedBox(height: 12),
        SocialMediaView(
          key: ValueKey(story.id),
          media: [story.media],
          onPlay: (_) => widget.onPlay(story),
        ),
        if (story.caption.isNotEmpty) SelectableText(story.caption),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: index == 0 ? null : () => show(index - 1),
              child: Text(labels.previousStory),
            ),
            Text('${index + 1}/${stories.length}'),
            TextButton(
              onPressed: index == stories.length - 1
                  ? null
                  : () => show(index + 1),
              child: Text(labels.nextStory),
            ),
          ],
        ),
      ],
    );
  }
}
