// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:shard_core/shard_core.dart' show webUri, stableArticleId;
import 'package:shard_core/portable_template.dart';
import 'package:shard_content_processing/shard_content_processing.dart' show formatFeedContent, escapeMarkdown;
import 'package:shard_sync/shard_sync.dart';

import 'shard_persistence.dart';
import 'sync_journal.dart';

/// Explicitly authorized non-sensitive public RSS/Atom test workspaces.
/// V2 transfers approved public metadata and plain text. Media, private/social
/// sources, credentials, vault paths and arbitrary settings remain excluded.
class PublicSyncDomain {
  PublicSyncDomain._(this.db, this.journal, this.workspace, this.writer, this.protocolMode);

  static const legacyMode = 'public-rss-test-v1';
  static const contentMode = 'public-rss-content-test-v2';
  static const organizationMode = 'public-rss-organization-test-v3';
  static const templateMode = 'public-rss-portable-templates-test-v4';
  static const videoMode = 'public-rss-video-test-v5';
  static const mode = 'public-rss-video-alias-test-v6';
  final String protocolMode;
  bool get includesAliases => protocolMode == mode;
  bool get includesVideo => includesAliases || protocolMode == videoMode;
  bool get includesContent => includesTemplates || protocolMode == organizationMode || protocolMode == contentMode;
  bool get includesOrganization => includesTemplates || protocolMode == organizationMode;
  bool get includesTemplates => includesVideo || protocolMode == templateMode;
  static bool supportsMode(Object? value) => value == mode || value == videoMode || value == templateMode || value == organizationMode || value == contentMode || value == legacyMode;
  static const templateSources = {'rss','youtube','instagram'};
  final ReaderDatabase db;
  final SyncJournal journal;
  final String workspace;
  final String writer;
  void Function()? onDirty;
  bool suspended = false;

  static final _id = RegExp(r'^[a-f0-9]{32}$');
  static final _article = RegExp(r'^article:[a-f0-9]{64}$');

  static String randomId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256)
      .toRadixString(16).padLeft(2, '0')).join();
  }

  /// Conservative transport gate. The user must additionally attest that the
  /// source URL, title and reading state are authorized and non-sensitive.
  static bool publicUrl(String value) {
    final uri = webUri(value);
    return uri != null && !uri.hasQuery && !uri.hasFragment &&
        uri.userInfo.isEmpty && value.length <= 2048;
  }

  static final _videoId = RegExp(r'^youtube:[A-Za-z0-9_-]{11}$');
  static final _channelId = RegExp(r'^UC[A-Za-z0-9_-]{22}$');

  // Accept only exact provider-generated URLs. No arbitrary query strings,
  // tracking parameters, handles, ports, credentials or other hosts.
  static bool _channelUrl(String raw) {
    final uri = webUri(raw);
    if(uri==null || raw.length>2048) return false;
    final String? id;
    try { id=uri.queryParameters['channel_id']; } on FormatException { return false; }
    return id != null && _channelId.hasMatch(id) &&
      raw == Uri.https('www.youtube.com','/feeds/videos.xml',{'channel_id':id}).toString();
  }

  static String? _videoKind(String id,String url) {
    if (!_videoId.hasMatch(id)) return null;
    final video = id.substring(8);
    if (url == Uri.https('www.youtube.com','/watch',{'v':video}).toString()) return 'video';
    if (url == Uri.https('www.youtube.com','/shorts/'+video).toString()) return 'shortVideo';
    return null;
  }

  static bool _sourceEligible(String type,String url,{required bool video}) =>
      ({'rss','atom'}.contains(type) && publicUrl(url)) ||
      (video && type=='youtube' && _channelUrl(url));

  static bool eligibleSource(Subscription source,{bool video=true}) =>
      _sourceEligible(source.sourceType,source.url,video:video);

  bool _eligibleItemId(String id) =>
      _article.hasMatch(id) || (includesVideo && _videoId.hasMatch(id));

  bool _validItemUrl(String id,String? url,String kind) {
    if (url==null) return false;
    if (includesVideo && _videoId.hasMatch(id)) return _videoKind(id,url)==kind;
    final uri=webUri(url);
    return kind=='article' && _article.hasMatch(id) && publicUrl(url) &&
        (!includesVideo || (uri!=null && stableArticleId(uri,'',uri)==id));
  }

  static Future<PublicSyncDomain?> resume(ReaderDatabase db) async {
    final storedMode = await db.getSetting('sync_domain');
    if (!supportsMode(storedMode)) return null;
    final journal = SyncJournal(db);
    await journal.initialize();
    final identity = await journal.identity();
    if (identity == null) throw StateError('Missing sync identity');
    final domain = PublicSyncDomain._(db, journal, identity.$1, identity.$2, storedMode!);
    await domain._initializeContent();
    domain.suspended = await db.getSetting('sync_suspended') == 'true';
    db.publicSync = domain;
    return domain;
  }

  static Future<PublicSyncDomain> attach(ReaderDatabase db, String workspace, {
    required bool joining,
    required Set<String> approvedSourceIds,
    String protocolMode = mode,
  }) async {
    if (!supportsMode(protocolMode)) throw const FormatException('Unsupported domain');
    if (db.publicSync != null || await db.getSetting('sync_domain') != null) {
      throw StateError('Installation already enrolled');
    }
    final journal = SyncJournal(db);
    final domain = PublicSyncDomain._(db, journal, workspace, randomId(), protocolMode);
    await db.transaction(() async {
      final sources = await db.getSubscriptions();
      if (joining && (sources.isNotEmpty ||
          await db.customSelect('SELECT 1 FROM feed_entries LIMIT 1').getSingleOrNull() != null ||
          await db.customSelect('SELECT 1 FROM folders LIMIT 1').getSingleOrNull() != null)) {
        throw StateError('Joining requires an empty installation');
      }
      if (!joining && approvedSourceIds.any((id) =>
          !sources.any((s) => s.id == id && eligibleSource(s,video:domain.includesVideo)))) {
        throw StateError('Source eligibility was not established');
      }
      await journal.initialize();
      if (await journal.identity() != null) throw StateError('Existing journal identity');
      await journal.attach(workspace, domain.writer);
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS sync_source_links(
          instance TEXT PRIMARY KEY, local_id TEXT NOT NULL, active INTEGER NOT NULL
        )''');
      await domain._initializeContent();
      if(domain.includesAliases) await db.delete(db.articleAliases).go();
      await db.setSetting('sync_domain', protocolMode);
      for (final source in sources.where((s) => approvedSourceIds.contains(s.id))) {
        await domain.authorizeSource(source.id);
      }
      if (!joining && domain.includesOrganization) {
        for (final key in _sharedSettings.keys) {
          final value = await db.getSetting(key);
          if (value != null) await domain.recordSetting(key,value);
        }
      }
    });
    db.publicSync = domain;
    return domain;
  }

  Future<void> _initializeContent() => db.customStatement('''
    CREATE TABLE IF NOT EXISTS sync_materialized_content(
      item_id TEXT NOT NULL, kind TEXT NOT NULL, hash TEXT NOT NULL,
      PRIMARY KEY(item_id,kind)
    )''');

  static bool _validDate(Object? value) {
    if (value is! String || value.length > 40) return false;
    final date = DateTime.tryParse(value);
    return date != null && date.isUtc;
  }

  bool _validMetadata(String id,Map<String,Object?> payload) =>
      payload.length == 5 && payload.keys.toSet().containsAll({'title','url','author','publishedAt','fetchedAt'}) &&
      payload['title'] is String && (payload['title'] as String).length <= 4096 &&
      payload['url'] is String && (_article.hasMatch(id)
        ? _validItemUrl(id,payload['url'] as String,'article')
        : includesVideo && _videoKind(id,payload['url'] as String)!=null) &&
      (payload['author'] == null || (payload['author'] is String &&
        (payload['author'] as String).length <= 1024)) &&
      (payload['publishedAt'] == null || _validDate(payload['publishedAt'])) &&
      _validDate(payload['fetchedAt']);

  Future<void> suspend() async {
    suspended = true;
    await db.setSetting('sync_suspended', 'true');
  }

  bool _validField(String field, Object? value) => switch (field) {
    'url' => value is String && (publicUrl(value) || (includesVideo && _channelUrl(value))),
    'name' => value is String && value.trim().isNotEmpty && value.length <= 1024,
    'sourceType' => value is String && ({'rss','atom'}.contains(value) || (includesVideo && value=='youtube')),
    'enabled' => value is bool,
    'retentionDays' => value == null || (value is int && value >= 0 && value <= 36500),
    _ => false,
  };

  // No arbitrary strings: paths, secrets, layout, cache limits, playback
  // position and custom export template text are not allowed in this mode.
  static const _sharedSettings = <String,(int,int)>{
    'retention_days':(0,36500),
    'rss_minutes':(1,1440),
    'youtube_minutes':(1,1440),
  };

  static bool _validSetting(String key,Object? value) {
    final range = _sharedSettings[key];
    return range != null && value is int && value >= range.$1 && value <= range.$2;
  }

  static bool _folderName(Object? value) => value is String &&
      value.trim().isNotEmpty && value.length <= 256 &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f]'));

  static bool _validCanonicalPayload(Map<String,Object?> value) {
    if(value.length!=2 || !value.containsKey('canonicalUrl') || !value.containsKey('blobHash')) return false;
    final raw=value['canonicalUrl'];
    final hash=value['blobHash'];
    if(raw==null && hash==null) return true;
    if(raw is! String || hash is! String || !publicUrl(raw)) return false;
    final uri=webUri(raw);
    return uri!=null && uri.scheme=='https' && uri.toString()==raw &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(hash);
  }

  /// Strict allowlist checked both on received batches and before publication.
  bool permitted(SyncEvent event) {
    if (suspended) return false;
    final payload = event.payload;
    if (event.entityType == 'subscription' && _id.hasMatch(event.entityId)) {
      if (event.operation == 'delete') return payload.isEmpty;
      if (event.operation == 'create') {
        return payload.keys.toSet().containsAll(
          {'url','name','sourceType','enabled','retentionDays'}) &&
          payload.length == 5 && payload.entries.every((e) => _validField(e.key,e.value)) &&
          _sourceEligible(payload['sourceType'] as String,payload['url'] as String,video:includesVideo);
      }
      if (event.operation == 'patch') {
        return payload.isNotEmpty && payload.entries.every((e) =>
          {'name','enabled','retentionDays'}.contains(e.key) && _validField(e.key,e.value));
      }
    }
    if (event.entityType == 'feedItemState' && _eligibleItemId(event.entityId)) {
      if (event.operation == 'patch') {
        return payload.isNotEmpty && payload.entries.every((e) =>
          {'read','saved'}.contains(e.key) && e.value is bool);
      }
      if (event.operation == 'exportSucceeded') {
        final id = payload['exportId'];
        return payload.length == 1 && id is String && _id.hasMatch(id);
      }
    }
    if (includesContent && event.operation == 'patch') {
      if (event.entityType == 'feedItem' && _eligibleItemId(event.entityId)) {
        return _validMetadata(event.entityId,payload);
      }
      if (event.entityType == 'feedItemSource') {
        final split = event.entityId.lastIndexOf(':');
        return split > 0 && _eligibleItemId(event.entityId.substring(0,split)) &&
          _id.hasMatch(event.entityId.substring(split+1)) &&
          payload.length == 1 && payload['present'] == true;
      }
      if (event.entityType == 'content') {
        final split = event.entityId.lastIndexOf(':');
        final hash = payload['blobHash'];
        return split > 0 && _article.hasMatch(event.entityId.substring(0,split)) &&
          {'feed','article'}.contains(event.entityId.substring(split+1)) &&
          payload.length == 1 && hash is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(hash);
      }
    }
    if (includesOrganization) {
      if (event.entityType == 'folder' && _id.hasMatch(event.entityId)) {
        if (event.operation == 'delete') return payload.isEmpty;
        return {'create','patch'}.contains(event.operation) &&
            payload.length == 1 && _folderName(payload['name']);
      }
      if (event.entityType == 'folderSubscription' && event.operation == 'patch') {
        final parts = event.entityId.split(':');
        return parts.length == 2 && parts.every(_id.hasMatch) &&
            payload.length == 1 && payload['present'] is bool;
      }
      if (event.entityType == 'setting' && event.operation == 'patch') {
        return payload.length == 1 && _validSetting(event.entityId,payload['value']);
      }
    }
    if(includesAliases && event.entityType=='articleCanonical' && event.operation=='patch') {
      return _article.hasMatch(event.entityId) && _validCanonicalPayload(payload);
    }
    if(includesTemplates && event.entityType=='template' && event.operation=='patch') {
      return templateSources.contains(event.entityId) && payload.length==1 &&
          isPortableTemplate(payload['text']);
    }
    return false;
  }

  Future<List<String>> _instances(String localId) async {
    final rows = await db.customSelect(
      'SELECT instance FROM sync_source_links WHERE local_id=? AND active=1 ORDER BY instance',
      variables: [Variable<String>(localId)],
    ).get();
    return rows.map((r) => r.read<String>('instance')).toList();
  }

  Future<bool> isSourceAuthorized(String localId) async =>
      !suspended && (await _instances(localId)).isNotEmpty;

  Future<bool> _itemEligible(String itemId,{bool allowRetainedState=false}) async {
    if (suspended || !_eligibleItemId(itemId)) return false;
    if (includesVideo) {
      final item=await (db.select(db.feedEntries)..where((t)=>t.id.equals(itemId))).getSingleOrNull();
      if(item==null || !_validItemUrl(itemId,item.url,item.kind)) return false;
    }
    final sources = await (db.select(db.feedEntrySources)
      ..where((t) => t.itemId.equals(itemId))).get();
    if (sources.isEmpty) {
      return includesAliases && allowRetainedState && await _retainedItemEligible(itemId);
    }
    for (final source in sources) {
      if (!await isSourceAuthorized(source.subscriptionId)) return false;
      if (includesVideo) {
        final sub=await (db.select(db.subscriptions)..where((t)=>t.id.equals(source.subscriptionId))).getSingleOrNull();
        if(sub==null || !eligibleSource(sub,video:true) ||
            (sub.sourceType=='youtube')!=_videoId.hasMatch(itemId)) return false;
      }
    }
    return true;
  }

  /// Retained state is eligible only with an actual previously authorized
  /// journal membership and a terminal tombstone for that exact instance.
  /// Read the validated immutable create event, since its field projection
  /// was removed by delete-wins. No new content is emitted for orphan items.
  Future<bool> _hasDeletedSource(String id) async {
    final rows=await db.customSelect(r'''
      SELECT DISTINCT json_extract(e.json,'$.payload.sourceType') AS source_type,
             json_extract(e.json,'$.payload.url') AS url
      FROM sync_field_versions v
      JOIN sync_tombstones t ON t.entity_type='subscription'
        AND t.entity_id=substr(v.entity_id,-32)
      JOIN sync_events e ON json_extract(e.json,'$.entityId')=t.entity_id
        AND json_extract(e.json,'$.entityType')='subscription'
        AND json_extract(e.json,'$.operation')='create'
      WHERE v.entity_type='feedItemSource' AND v.entity_id LIKE ?
        AND v.field='present' AND v.json='true'
      ''',variables:[Variable<String>(id+':%')]).get();
    return rows.any((row) {
      final type=row.readNullable<String>('source_type');
      final url=row.readNullable<String>('url');
      return type!=null && url!=null && _sourceEligible(type,url,video:includesVideo) &&
        (type=='youtube')==_videoId.hasMatch(id);
    });
  }

  Future<bool> _retainedItemEligible(String id) async {
    final metadata=await journal.values('feedItem',id);
    if(metadata==null || !_validMetadata(id,metadata)) return false;
    final entry=await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    return entry!=null && entry.url==metadata['url'] && await _hasDeletedSource(id);
  }

  Future<void> _revisitSourceItems(String instance) async {
    if(!includesContent) return;
    final pending=await db.customSelect(
      "SELECT DISTINCT entity_id FROM sync_field_versions WHERE entity_type='feedItemSource' AND entity_id LIKE ?",
      variables:[Variable<String>('%:'+instance)]).get();
    for(final relation in pending) {
      final key=relation.read<String>('entity_id');
      await _materializeItem(key.substring(0,key.lastIndexOf(':')));
    }
  }

  Future<void> _append(String type,String id,String op,Map<String,Object?> payload) async {
    if (suspended) return;
    // Journal's transaction nests inside the original ReaderDatabase mutation.
    await journal.append(
      entityType:type,entityId:id,operation:op,payload:payload,
      permitted:true,materialize:(event) async {
        if (!permitted(event)) throw const FormatException('Ineligible event');
      },
    );
    onDirty?.call();
  }

  Future<void> authorizeSource(String localId) => db.transaction(() async {
    if (suspended) throw StateError('Workspace suspended');
    final source = await (db.select(db.subscriptions)
      ..where((t) => t.id.equals(localId))).getSingleOrNull();
    if (source == null || !eligibleSource(source,video:includesVideo)) throw StateError('Ineligible source');
    if ((await _instances(localId)).isNotEmpty) return;
    // A new remote subscription instance ID is never reused after deletion.
    final instance = randomId();
    await db.customStatement('INSERT INTO sync_source_links VALUES(?,?,1)',[instance,localId]);
    await _append('subscription',instance,'create',{
      'url':source.url,'sourceType':source.sourceType,'name':source.name,
      'enabled':source.enabled,'retentionDays':source.retentionDays,
    });
    if (includesOrganization) {
      final folders = await (db.select(db.folderSubscriptions)
        ..where((t)=>t.subscriptionId.equals(localId))).get();
      for (final folder in folders) {
        if (await isFolderShared(folder.folderId)) {
          await _recordMembership(folder.folderId,instance,true);
        }
      }
    }
    final items = await (db.select(db.feedEntrySources)
      ..where((t) => t.subscriptionId.equals(localId))).get();
    for (final link in items) {
      if (!await _itemEligible(link.itemId)) continue;
      await recordItem(link.itemId, localAcquisition:false);
      final article = await db.getArticle(link.itemId);
      if (article != null) await recordArticle(link.itemId,article.plainText,localAcquisition:false);
      final state = await (db.select(db.itemStates)
        ..where((t) => t.itemId.equals(link.itemId))).getSingleOrNull();
      if (state == null) continue;
      final payload = <String,Object?>{
        if (state.isRead) 'read':true,
        if (state.saved) 'saved':true,
      };
      if (payload.isNotEmpty) await recordState(link.itemId,payload);
      if (state.exported) await recordExport(link.itemId);
    }
  });

  /// Only explicitly approved, public URL articles are eligible. Original feed
  /// HTML and richer local reader markup are never replaced with remote HTML.
  Future<void> recordItem(String id,{bool localAcquisition=true}) async {
    if (!includesContent || !await _itemEligible(id)) return;
    final item = await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    if (item == null || !_validItemUrl(id,item.url,item.kind)) return;
    final previous = await journal.values('feedItem',id);
    final metadata = <String,Object?>{
      'url':item.url,'title':item.title,'author':item.author,
      'publishedAt':item.publishedAt?.toUtc().toIso8601String(),
      'fetchedAt':previous?['fetchedAt'] ?? item.fetchedAt.toUtc().toIso8601String(),
    };
    if (!_validMetadata(id,metadata)) return;
    if (previous == null || canonicalJson(previous)!=canonicalJson(metadata)) {
      await _append('feedItem',id,'patch',metadata);
    }
    final memberships = await (db.select(db.feedEntrySources)
      ..where((t)=>t.itemId.equals(id))).get();
    for (final membership in memberships) {
      for (final instance in await _instances(membership.subscriptionId)) {
        final relation = id + ':' + instance;
        if ((await journal.values('feedItemSource',relation))?['present'] != true) {
          await _append('feedItemSource',relation,'patch',{'present':true});
        }
      }
    }
    // Public video metadata and logical state only. Descriptions, media and
    // transcripts are not published by V5.
    if (_videoId.hasMatch(id)) return;
    if (localAcquisition) await _clearRemoteMarker(id,'feed');
    final plain = formatFeedContent(item.feedContent,Uri.parse(item.url!)).plainText;
    await _recordText(id,'feed',plain);
  }

  Future<void> recordArticle(String id,String text,{bool localAcquisition=true}) async {
    if (!includesContent || !_article.hasMatch(id) || !await _itemEligible(id)) return;
    final item = await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    if (item?.url == null || !publicUrl(item!.url!)) return;
    if (localAcquisition) await _clearRemoteMarker(id,'article');
    await _recordText(id,'article',text);
    if(includesAliases) await _recordCanonical(id,localAcquisition:localAcquisition);
  }

  Future<void> _clearRemoteMarker(String id,String kind) =>
      db.customStatement('DELETE FROM sync_materialized_content WHERE item_id=? AND kind=?',[id,kind]);

  Future<void> _recordText(String id,String kind,String text) async {
    if (text.isEmpty) return;
    final SyncBlob blob;
    final List<int> encoded;
    try {
      blob = SyncBlob(text);
      encoded = blob.encode();
    } on FormatException {
      // Oversized content remains local; never fail a confirmed user mutation
      // merely because an optional sync representation exceeds the wire limit.
      return;
    }
    final entity = id + ':' + kind;
    if ((await journal.values('content',entity))?['blobHash'] == blob.hash) return;
    await journal.cacheBlob(blob.hash,Uint8List.fromList(encoded));
    await _append('content',entity,'patch',{'blobHash':blob.hash});
  }

  /// Canonical evidence uses only a hash already published by the content
  /// journal. Both members must be eligible independently; no canonical URL
  /// is transmitted until it is also an authorized, acquired article URL.
  Future<({String canonical,String hash})?> _localProof(String id) async {
    if(!await _itemEligible(id) || !_article.hasMatch(id)) return null;
    final entry=await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    final article=await db.getArticle(id);
    final canonical=webUri(article?.canonicalUrl);
    final source=webUri(entry?.url);
    if(article==null || source==null || canonical==null ||
        canonical.origin!=source.origin || article.plainText.length<120 ||
        !publicUrl(canonical.toString()) || canonical.scheme!='https') return null;
    final String hash;
    try { hash=SyncBlob(article.plainText).hash; } on FormatException { return null; }
    if((await journal.values('content',id+':article'))?['blobHash']!=hash) return null;
    final metadata=await journal.values('feedItem',id);
    if(metadata==null || !_validMetadata(id,metadata) || metadata['url']!=entry?.url) return null;
    return (canonical:canonical.toString(),hash:hash);
  }

  Future<void> _publishCanonical(String id,String? canonical,String? hash) async {
    final payload=<String,Object?>{'canonicalUrl':canonical,'blobHash':hash};
    final prior=await journal.values('articleCanonical',id);
    if(prior?['canonicalUrl']==canonical && prior?['blobHash']==hash) return;
    await _append('articleCanonical',id,'patch',payload);
  }

  Future<void> _recordCanonical(String id,{required bool localAcquisition}) async {
    final candidate=await _localProof(id);
    if(candidate==null) {
      if(localAcquisition) await _publishCanonical(id,null,null);
      await reconcileSharedAliases(id);
      return;
    }
    final canonical=Uri.parse(candidate.canonical);
    final root=stableArticleId(canonical,'',canonical);
    final rootProof=await _localProof(root);
    final ownArticle=await db.getArticle(id);
    final rootArticle=await db.getArticle(root);
    if(rootProof==null || rootProof.canonical!=candidate.canonical ||
        rootProof.hash!=candidate.hash || ownArticle==null || rootArticle==null ||
        ownArticle.markdown!=rootArticle.markdown ||
        ownArticle.plainText!=rootArticle.plainText) {
      if(localAcquisition) await _publishCanonical(id,null,null);
      await reconcileSharedAliases(id);
      return;
    }
    await _publishCanonical(root,rootProof.canonical,rootProof.hash);
    await _publishCanonical(id,candidate.canonical,candidate.hash);
    // Opposite acquisition order: when the root becomes available, publish
    // previously acquired eligible aliases with the same verified extracts.
    if(id==root) {
      final candidates=await (db.select(db.articleContents)
        ..where((t)=>t.canonicalUrl.equals(candidate.canonical))).get();
      for(final other in candidates) {
        if(other.itemId==root || other.markdown!=rootArticle.markdown ||
            other.plainText!=rootArticle.plainText) continue;
        final proof=await _localProof(other.itemId);
        if(proof==null || proof.canonical!=candidate.canonical || proof.hash!=candidate.hash) continue;
        await _publishCanonical(other.itemId,proof.canonical,proof.hash);
      }
    }
    await reconcileSharedAliases(root);
    if(id!=root) await reconcileSharedAliases(id);
  }

  /// The logical proof is versioned independently from the local projection.
  /// Stale proof, a changed content hash, missing parent/source, or an
  /// unapproved local association makes the item remain distinct.
  Future<({String canonical,String hash})?> _sharedProof(String id) async {
    if(!_article.hasMatch(id) || !await _itemEligible(id)) return null;
    final proof=await journal.values('articleCanonical',id);
    if(proof==null || !_validCanonicalPayload(proof) || proof['canonicalUrl']==null) return null;
    final canonical=proof['canonicalUrl'] as String;
    final hash=proof['blobHash'] as String;
    final metadata=await journal.values('feedItem',id);
    if(metadata==null || !_validMetadata(id,metadata)) return null;
    final source=Uri.parse(metadata['url'] as String);
    if(source.origin!=Uri.parse(canonical).origin ||
        (await journal.values('content',id+':article'))?['blobHash']!=hash) return null;
    final entry=await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    if(entry?.url!=source.toString()) return null;
    final article=await db.getArticle(id);
    if(article==null || article.plainText.length<120) return null;
    try {
      if(SyncBlob(article.plainText).hash!=hash) return null;
    } on FormatException { return null; }
    return (canonical:canonical,hash:hash);
  }

  Future<void> reconcileSharedAliases(String id) async {
    if(!includesAliases || !_article.hasMatch(id)) return;
    await (db.delete(db.articleAliases)..where((t)=>
      t.aliasId.equals(id) | t.canonicalId.equals(id))).go();
    final proof=await _sharedProof(id);
    if(proof==null) return;
    final uri=Uri.parse(proof.canonical);
    final root=stableArticleId(uri,'',uri);
    final target=await _sharedProof(root);
    if(target==null || target.canonical!=proof.canonical || target.hash!=proof.hash) return;
    Future<void> link(String alias) async {
      if(alias==root) return;
      final evidence=await _sharedProof(alias);
      if(evidence==null || evidence.canonical!=proof.canonical || evidence.hash!=proof.hash) return;
      await db.into(db.articleAliases).insertOnConflictUpdate(
        ArticleAliasesCompanion.insert(aliasId:alias,canonicalId:root));
    }
    if(id!=root) {
      await link(id);
      return;
    }
    final candidates=await db.customSelect(
      "SELECT entity_id FROM sync_field_versions WHERE entity_type='articleCanonical' AND field='canonicalUrl' AND json=?",
      variables:[Variable<String>(canonicalJson(proof.canonical))]).get();
    for(final row in candidates) {
      await link(row.read<String>('entity_id'));
    }
  }

  Future<void> _materializeItem(String id) async {
    await _materializeItemData(id);
    await reconcileSharedAliases(id);
  }

  Future<void> _materializeItemData(String id) async {
    if (!includesContent) return;
    final metadata = await journal.values('feedItem',id);
    if (metadata == null || !_validMetadata(id,metadata)) return;
    final rows = await db.customSelect('''
      SELECT DISTINCT l.local_id FROM sync_field_versions v
      JOIN sync_source_links l ON l.instance=substr(v.entity_id,-32)
      WHERE v.entity_type='feedItemSource' AND v.entity_id LIKE ?
        AND v.field='present' AND v.json='true' AND l.active=1
      ''',variables:[Variable<String>(id + ':%')]).get();
    final sources = <String>{};
    for(final row in rows) {
      final localId=row.read<String>('local_id');
      final sub=await (db.select(db.subscriptions)..where((t)=>t.id.equals(localId))).getSingleOrNull();
      if(sub!=null && eligibleSource(sub,video:includesVideo) &&
          (sub.sourceType=='youtube')==_videoId.hasMatch(id)) sources.add(localId);
    }
    final state = await journal.values('feedItemState',id);
    final existing = await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingleOrNull();
    if (sources.isEmpty) {
      // Deletion and a later/concurrent save are independent. Never revive
      // the subscription. Recover the allowed item if saved, or update an
      // already retained local copy; avoid importing unsaved historical
      // orphans into a fresh installation.
      if(!includesAliases || (existing==null && state?['saved']!=true) ||
          !await _hasDeletedSource(id)) return;
    }
    final evicted = await (db.select(db.evictedEntries)
      ..where((t)=>t.itemId.equals(id))).getSingleOrNull();
    if (evicted != null) {
      if (state?['saved'] != true && state?['read'] != false) return;
      await (db.delete(db.evictedEntries)..where((t)=>t.itemId.equals(id))).go();
    }
    if (existing != null && !await _itemEligible(id,allowRetainedState:true)) return;
    await db.into(db.feedEntries).insertOnConflictUpdate(FeedEntriesCompanion.insert(
      id:id,externalId:existing?.externalId ?? id,title:metadata['title'] as String,
      kind:_videoKind(id,metadata['url'] as String)??'article',url:Value(metadata['url'] as String),
      publishedAt:Value(metadata['publishedAt'] == null ? null :
        DateTime.parse(metadata['publishedAt'] as String)),
      fetchedAt:DateTime.parse(metadata['fetchedAt'] as String),
      feedContent:existing?.feedContent ?? '',author:Value(metadata['author'] as String?),
    ));
    for (final source in sources) {
      await db.into(db.feedEntrySources).insert(
        FeedEntrySourcesCompanion.insert(itemId:id,subscriptionId:source),
        mode:InsertMode.insertOrIgnore);
    }
    await db.into(db.itemStates).insert(ItemStatesCompanion.insert(itemId:id),
      mode:InsertMode.insertOrIgnore);
    if (!_videoId.hasMatch(id)) {
      await _materializeText(id,'feed');
      await _materializeText(id,'article');
    }
    await db.reindexItem(id);
    await applyItemState(id);
  }

  Future<void> _materializeText(String id,String kind) async {
    final hash = (await journal.values('content',id+':'+kind))?['blobHash'];
    if (hash is! String) return;
    final marker = await db.customSelect(
      'SELECT hash FROM sync_materialized_content WHERE item_id=? AND kind=?',
      variables:[Variable<String>(id),Variable<String>(kind)]).getSingleOrNull();
    if (marker?.read<String>('hash') == hash) {
      if (kind == 'article' && await db.getArticle(id) != null) return;
      if (kind == 'feed') {
        final entry = await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingle();
        if (entry.feedContent.isNotEmpty) return;
      }
    }
    final blob = await journal.readBlob(hash);
    if (blob == null) throw StateError('Referenced content blob is missing');
    if (kind == 'feed') {
      final item = await (db.select(db.feedEntries)..where((t)=>t.id.equals(id))).getSingle();
      if (marker == null && item.feedContent.isNotEmpty) return;
      final safe = const HtmlEscape().convert(blob.text);
      await (db.update(db.feedEntries)..where((t)=>t.id.equals(id))).write(
        FeedEntriesCompanion(feedContent:Value('<p>'+safe+'</p>')));
    } else {
      final article = await db.getArticle(id);
      if (marker == null && article != null) return;
      final markdown = blob.text.split('\n').map(escapeMarkdown).join('\n');
      await db.into(db.articleContents).insertOnConflictUpdate(
        ArticleContentsCompanion.insert(itemId:id,markdown:markdown,plainText:blob.text));
    }
    await db.customStatement('INSERT OR REPLACE INTO sync_materialized_content VALUES(?,?,?)',
      [id,kind,hash]);
  }

  Future<bool> isFolderShared(String id) async =>
      includesOrganization && (await journal.values('folder',id))?['name'] is String;

  /// Sharing is a distinct, explicit user action. A folder already containing
  /// any non-authorized source cannot be shared. Later local-only memberships
  /// never enter the journal; shared folder names remain explicitly shared.
  Future<void> authorizeFolder(String id) => db.transaction(() async {
    if (!includesOrganization || suspended || !_id.hasMatch(id)) {
      throw StateError('Folder sharing unavailable');
    }
    if (await isFolderShared(id)) return;
    if (await journal.values('folder',id) == null) {
      throw StateError('Deleted folder identity cannot be reused');
    }
    final folder = await (db.select(db.folders)..where((t)=>t.id.equals(id))).getSingleOrNull();
    if (folder == null || !_folderName(folder.name)) throw StateError('Invalid folder');
    final memberships = await (db.select(db.folderSubscriptions)
      ..where((t)=>t.folderId.equals(id))).get();
    for (final member in memberships) {
      if (!await isSourceAuthorized(member.subscriptionId)) {
        throw StateError('All existing folder members must be authorized');
      }
    }
    await _append('folder',id,'create',{'name':folder.name});
    for (final member in memberships) {
      for (final instance in await _instances(member.subscriptionId)) {
        await _recordMembership(id,instance,true);
      }
    }
  });

  Future<void> folderChanged(String id,String name) async {
    if (!suspended && await isFolderShared(id)) {
      await _append('folder',id,'patch',{'name':name});
    }
  }

  Future<void> folderRemoved(String id) async {
    if (!suspended && await isFolderShared(id)) {
      await _append('folder',id,'delete',{});
    }
  }

  Future<void> _recordMembership(String folder,String instance,bool present) async {
    final id = folder+':'+instance;
    if ((await journal.values('folderSubscription',id))?['present'] == present) return;
    await _append('folderSubscription',id,'patch',{'present':present});
  }

  Future<void> foldersChanged(String source,Set<String> before,Set<String> after) async {
    if (!includesOrganization || suspended) return;
    final instances = await _instances(source);
    if (instances.isEmpty) return;
    for (final id in {...before,...after}) {
      if (before.contains(id) == after.contains(id) || !await isFolderShared(id)) continue;
      for (final instance in instances) {
        await _recordMembership(id,instance,after.contains(id));
      }
    }
  }

  /// Publication is a separate explicit action, never a side effect of editing
  /// a local template. Shared projections and local overrides are independent.
  Future<void> publishTemplate(String source,String text) => db.transaction(() async {
    if(!includesTemplates || suspended || !templateSources.contains(source) ||
        !isPortableTemplate(text)) {
      throw const FormatException('Template is not eligible for shared publication');
    }
    if((await journal.values('template',source))?['text']!=text) {
      await _append('template',source,'patch',{'text':text});
    }
    await db.setSetting('shared_template:'+source,text,emitSync:false);
    await db.setSetting('template_override:'+source,'false',emitSync:false);
  });

  /// A pre-existing local template is preserved when the first remote version
  /// arrives. Fresh installations without an override follow shared updates.
  Future<void> _materializeTemplate(String source) async {
    final text=(await journal.values('template',source))?['text'];
    if(!isPortableTemplate(text)) return;
    if(await db.getSetting('shared_template:'+source)==null &&
        await db.getSetting('template_override:'+source)==null &&
        await db.getSetting('template:'+source)!=null) {
      await db.setSetting('template_override:'+source,'true',emitSync:false);
    }
    await db.setSetting('shared_template:'+source,text as String,emitSync:false);
  }

  static Future<String?> effectiveTemplate(ReaderDatabase db,String source) async {
    if(!templateSources.contains(source)) throw ArgumentError.value(source);
    final local=await db.getSetting('template:'+source);
    final shared=await db.getSetting('shared_template:'+source);
    final override=await db.getSetting('template_override:'+source);
    if(override!='true' && isPortableTemplate(shared)) return shared;
    return local;
  }

  Future<void> recordSetting(String key,String raw) async {
    if (!includesOrganization || suspended) return;
    final value = int.tryParse(raw);
    if (!_validSetting(key,value)) return;
    if ((await journal.values('setting',key))?['value'] == value) return;
    await _append('setting',key,'patch',{'value':value});
  }

  Future<void> _materializeFolder(String id) async {
    final fields = await journal.values('folder',id);
    if (fields == null) {
      await db.removeFolder(id,emitSync:false);
      return;
    }
    final name = fields['name'];
    if (!_folderName(name)) return;
    await db.into(db.folders).insertOnConflictUpdate(FoldersCompanion.insert(id:id,name:name as String));
    // A link may have arrived before its parent folder or subscription.
    final rows = await db.customSelect('''
      SELECT DISTINCT l.local_id FROM sync_field_versions v
      JOIN sync_source_links l ON l.instance=substr(v.entity_id,-32)
      WHERE v.entity_type='folderSubscription' AND v.entity_id LIKE ? AND l.active=1
      ''',variables:[Variable<String>(id+':%')]).get();
    for (final row in rows) {
      await _reconcileMembership(id,row.read<String>('local_id'));
    }
  }

  Future<void> _reconcileMembership(String folder,String localId) async {
    if (!await isFolderShared(folder)) return;
    if (await (db.select(db.folders)..where((t)=>t.id.equals(folder))).getSingleOrNull() == null) return;
    if (await (db.select(db.subscriptions)..where((t)=>t.id.equals(localId))).getSingleOrNull() == null) return;
    final rows = await db.customSelect('''
      SELECT v.json FROM sync_field_versions v
      JOIN sync_source_links l ON l.instance=substr(v.entity_id,-32)
      WHERE v.entity_type='folderSubscription' AND v.entity_id LIKE ?
        AND v.field='present' AND l.active=1 AND l.local_id=?
      ORDER BY v.clock DESC,v.writer DESC,v.sequence DESC LIMIT 1
      ''',variables:[Variable<String>(folder+':%'),Variable<String>(localId)]).get();
    if (rows.isEmpty) return;
    if (rows.single.read<String>('json') == 'true') {
      await db.into(db.folderSubscriptions).insert(
        FolderSubscriptionsCompanion.insert(folderId:folder,subscriptionId:localId),
        mode:InsertMode.insertOrIgnore);
    } else {
      await (db.delete(db.folderSubscriptions)..where((t)=>
        t.folderId.equals(folder) & t.subscriptionId.equals(localId))).go();
    }
  }

  Future<void> _reconcileSourceFolders(String localId) async {
    if (!includesOrganization) return;
    final rows = await db.customSelect('''
      SELECT DISTINCT substr(v.entity_id,1,32) AS folder_id
      FROM sync_field_versions v JOIN sync_source_links l
      ON l.instance=substr(v.entity_id,-32)
      WHERE v.entity_type='folderSubscription' AND l.local_id=?
      ''',variables:[Variable<String>(localId)]).get();
    for (final row in rows) {
      await _reconcileMembership(row.read<String>('folder_id'),localId);
    }
  }

  Future<void> sourceChanged(String localId,Map<String,Object?> fields) async {
    if (suspended) return;
    final instances = await _instances(localId);
    // A logical source can have several concurrently created instances.
    // Apply the edit to all active instances so deleting one does not erase it.
    for(final instance in instances) {
      await _append('subscription',instance,'patch',fields);
    }
  }

  Future<void> sourceRemoved(String localId) async {
    if (suspended) return;
    for (final instance in await _instances(localId)) {
      await _append('subscription',instance,'delete',{});
      await db.customStatement('UPDATE sync_source_links SET active=0 WHERE instance=?',[instance]);
    }
  }

  Future<void> recordState(String id,Map<String,Object?> fields) async {
    if (await _itemEligible(id,allowRetainedState:true)) await _append('feedItemState',id,'patch',fields);
  }

  Future<void> recordExport(String id) async {
    if (await _itemEligible(id,allowRetainedState:true)) {
      await _append('feedItemState',id,'exportSucceeded',{'exportId':randomId()});
    }
  }

  /// State may precede the local feed item. Retain the projection in the
  /// journal, then materialize when the item is independently acquired.
  Future<void> applyItemState(String id) async {
    if (!await _itemEligible(id,allowRetainedState:true)) return;
    final fields = await journal.values('feedItemState',id);
    if (fields == null || fields.isEmpty) return;
    await (db.update(db.itemStates)..where((t) => t.itemId.equals(id))).write(
      ItemStatesCompanion(
        isRead: fields['read'] is bool ? Value(fields['read'] as bool) : const Value.absent(),
        saved: fields['saved'] is bool ? Value(fields['saved'] as bool) : const Value.absent(),
        exported: fields.keys.any((key) => key.startsWith('export:')) ?
          const Value(true) : const Value.absent(),
      ),
    );
  }

  Future<void> materialize(SyncEvent event) async {
    if (!permitted(event)) throw const FormatException('Ineligible remote event');
    if(event.entityType=='articleCanonical') {
      await reconcileSharedAliases(event.entityId);
      return;
    }
    if(event.entityType=='template') {
      await _materializeTemplate(event.entityId);
      return;
    }
    if (event.entityType == 'folder') {
      await _materializeFolder(event.entityId);
      return;
    }
    if (event.entityType == 'folderSubscription') {
      final parts = event.entityId.split(':');
      final link = await db.customSelect(
        'SELECT local_id FROM sync_source_links WHERE instance=? AND active=1',
        variables:[Variable<String>(parts[1])]).getSingleOrNull();
      if (link != null) await _reconcileMembership(parts[0],link.read<String>('local_id'));
      return;
    }
    if (event.entityType == 'setting') {
      final value = (await journal.values('setting',event.entityId))?['value'];
      if (_validSetting(event.entityId,value)) {
        await db.setSetting(event.entityId,value.toString(),emitSync:false);
      }
      return;
    }
    if (event.entityType == 'feedItemState') {
      await _materializeItem(event.entityId);
      await applyItemState(event.entityId);
      return;
    }
    if (event.entityType == 'feedItem') {
      await _materializeItem(event.entityId);
      return;
    }
    if (event.entityType == 'feedItemSource' || event.entityType == 'content') {
      await _materializeItem(event.entityId.substring(0,event.entityId.lastIndexOf(':')));
      return;
    }
    final fields = await journal.values('subscription',event.entityId);
    final existing = await db.customSelect(
      'SELECT local_id FROM sync_source_links WHERE instance=?',
      variables:[Variable<String>(event.entityId)],
    ).getSingleOrNull();
    if (fields == null) {
      if (existing != null) {
        final localId = existing.read<String>('local_id');
        await db.customStatement('UPDATE sync_source_links SET active=0 WHERE instance=?',
          [event.entityId]);
        if ((await _instances(localId)).isEmpty) {
          await db.removeSubscription(localId,keepItems:true,emitSync:false);
        } else {
          await _reconcile(localId);
          await _reconcileSourceFolders(localId);
        }
      }
      // A late create after a tombstone may supply missing authorization
      // provenance, even though its subscription is never materialized.
      if(includesAliases) await _revisitSourceItems(event.entityId);
      return;
    }
    final url = fields['url'];
    final name = fields['name'];
    final type = fields['sourceType'];
    if (url is! String || name is! String || type is! String) return;
    if (!_sourceEligible(type,url,video:includesVideo)) {
      throw const FormatException('Invalid source projection');
    }
    final row = await (db.select(db.subscriptions)
      ..where((t) => t.url.equals(url))).getSingleOrNull();
    final localId = existing?.read<String>('local_id') ?? row?.id ?? url;
    if (row == null) {
      await db.into(db.subscriptions).insert(SubscriptionsCompanion.insert(
        id:localId,url:url,name:name,sourceType:type,
      ));
    } else if (row.id != localId || row.sourceType!=type || !eligibleSource(row,video:includesVideo)) {
      throw StateError('Conflicting or ineligible local source');
    }
    await db.customStatement('INSERT OR IGNORE INTO sync_source_links VALUES(?,?,1)',
      [event.entityId,localId]);
    await _reconcile(localId);
    await _reconcileSourceFolders(localId);
    await _revisitSourceItems(event.entityId);
  }

  /// Independent additions of the same URL can have different instance IDs.
  /// Alias instances share a local source and merge properties by version.
  /// Tombstoned instances never become active again.
  Future<void> _reconcile(String localId) async {
    final rows = await db.customSelect('''
      SELECT v.field,v.json FROM sync_field_versions v
      JOIN sync_source_links l ON l.instance=v.entity_id
      WHERE v.entity_type='subscription' AND l.local_id=? AND l.active=1
      ORDER BY v.clock DESC,v.writer DESC,v.sequence DESC
      ''',variables:[Variable<String>(localId)]).get();
    final fields = <String,Object?>{};
    for (final row in rows) {
      fields.putIfAbsent(row.read<String>('field'),() => jsonDecode(row.read<String>('json')));
    }
    await (db.update(db.subscriptions)..where((t) => t.id.equals(localId))).write(
      SubscriptionsCompanion(
        name:fields['name'] is String ? Value(fields['name'] as String) : const Value.absent(),
        enabled:fields['enabled'] is bool ? Value(fields['enabled'] as bool) : const Value.absent(),
        retentionDays:fields.containsKey('retentionDays') ?
          Value(fields['retentionDays'] as int?) : const Value.absent(),
      ),
    );
    final items = await (db.select(db.feedEntrySources)
      ..where((t) => t.subscriptionId.equals(localId))).get();
    for (final item in items) {
      await db.reindexItem(item.itemId);
      await applyItemState(item.itemId);
    }
  }
}
