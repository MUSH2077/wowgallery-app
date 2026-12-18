import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

/// Runs on the workstation after device startup. Only public test material
/// and signed packages are sent to the isolated test installation.
Future<Map<String, dynamic>> signBoundaryPackages() async {
  final random = Random.secure();
  String nextId() =>
      'source-${List.generate(12, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  final signer = Ed25519();
  final pair = await signer.newKeyPair();
  final publisher = nextId();
  final stream = nextId(),
      local = nextId(),
      remote = nextId(),
      content = nextId(),
      service = nextId();
  final shelf = nextId(), list = nextId();
  final wire = <String, dynamic>{};
  Future<void> pack(
    String name,
    String id,
    Map<String, dynamic> declaration, {
    String version = '1.0.0',
    Map<String, dynamic> grants = const {},
    String logic = '',
    bool incompatible = false,
  }) async {
    final manifest = {
      'id': id,
      'name': 'Independent $name',
      'publisher': publisher,
      'version': version,
      'sdkMajor': 1,
      'sdk': {
        'min': incompatible ? '1.99.0' : '1.22.0',
        'maxExclusive': '2.0.0',
      },
      ...grants,
    };
    final source =
        """
import 'dart:convert';
Future<dynamic> sourcePlugin(Map request) async {
  final op=request['operation'];
  final config=request['config'] ?? {};
  final spec=jsonDecode(${jsonEncode(jsonEncode(declaration))});
  $logic
  if(op=='describe')return spec;
  return {'_error':'unsupported'};
}
""";
    final archive = Archive()
      ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
      ..addFile(ArchiveFile.string('main.dart', source));
    final bytes = ZipEncoder().encode(archive);
    wire[name] = {
      'id': id,
      'sha256': sha256.convert(bytes).toString(),
      'bytes': base64Encode(bytes),
      'signature': base64Encode(
        (await signer.sign(bytes, keyPair: pair)).bytes,
      ),
    };
  }

  for (final name in ['plain', 'track', 'expanded', 'future', 'broken']) {
    final overlay = name == 'track';
    await pack(
      name,
      stream,
      name == 'broken'
          ? {}
          : {
              'operations': ['resolveMedia', if (overlay) 'timeline'],
              'playback': {
                'containers': ['video/mp4'],
                if (overlay) 'danmakuOperation': 'timeline',
              },
            },
      version: name == 'plain'
          ? '1.0.0'
          : overlay
          ? '1.0.1'
          : '1.0.2',
      incompatible: name == 'future',
      grants: {
        'permissions': ['http', if (name == 'expanded') 'download'],
        'domains': ['@configured'],
      },
      logic:
          "if(op=='resolveMedia')return {'kind':'http','locator':config['baseUrl']+'/clip.mp4','mimeType':'video/mp4'}; if(op=='timeline')return {'assetId':request['parameters']['assetId'],'cues':[]};",
    );
  }
  for (final device in [true, false]) {
    await pack(
      device ? 'local' : 'remote',
      device ? local : remote,
      {
        'operations': ['browse', 'resolveMedia'],
        'mediaPolicy': {
          'origin': device ? 'device' : 'remote',
          'kinds': ['image'],
          'uses': ['preview', if (device) 'edit'],
        },
      },
      grants: {
        'category': 'library',
        'permissions': [if (device) 'documents' else 'webdav'],
      },
    );
  }
  await pack(
    'content',
    content,
    {
      'operations': [
        'browse',
        'search',
        'comments',
        'followingGroups',
        'sendComment',
        'commitShelf',
      ],
      'commentFeed': {'operation': 'comments', 'readOnly': true},
      'commentEditor': {'operation': 'sendComment', 'enabled': false},
      'entries': [
        {
          'id': shelf,
          'label': 'Renamed shelf',
          'operation': 'followingGroups',
          'backup': {'category': 'followingGroups'},
          'collectionTarget': {'entry': list, 'parameter': 'group'},
        },
        {'id': list, 'label': 'Translated works', 'operation': 'browse'},
        {
          'id': 'unsafe',
          'operation': 'commitShelf',
          'backup': {'category': 'favorites'},
        },
      ],
      'navigation': {
        'destinations': [
          {
            'id': 'library',
            'section': 'personal',
            'label': 'Collections',
            'entries': [shelf, list, 'unsafe'],
          },
        ],
      },
      'actions': [
        {
          'id': 'visibleButton',
          'operation': 'commitShelf',
          'confirmedWrite': true,
        },
      ],
      'browseSpecs': [
        {
          'entry': list,
          'operation': 'browse',
          'filters': [
            {'key': 'group'},
            {'role': 'creator', 'key': 'authorAlias'},
          ],
        },
      ],
      'search': {
        'targets': [
          {'id': 'works', 'entry': list},
        ],
      },
    },
    grants: {
      'permissions': ['secrets'],
    },
    logic: """
    if(op=='describe' && request['validateOnly']!=true){
      final credentials=await hostCall('credentials',{});
      if(credentials['userId']!=null){
        spec['commentEditor']['enabled']=true;
        spec['commentFeed']['readOnly']=false;
      }
    }
    if(op=='comments')return {'comments':[{'id':'one','text':config['label']}]};
    if(op=='search'||op=='browse'||op=='followingGroups')return {'works':[]};
    if(op=='sendComment')return {'unexpectedDispatch':true};
""",
  );
  await pack(
    'service',
    service,
    {
      'operations': ['imageSearch'],
      'imageSearch': {
        'acceptedMimeTypes': ['image/png'],
        'maxBytes': 8388608,
        'maxWidth': 2560,
        'maxHeight': 2560,
        'uploadTargets': [
          {'origin': 'https://search.example', 'path': '/query'},
        ],
      },
    },
    grants: {
      'role': 'imageSearch',
      'permissions': ['upload'],
      'domains': ['search.example'],
      'requiredHostCapabilities': [
        'imageSearch.service',
        'imageUpload.scoped',
        'imageSearch.providerMetadata',
      ],
      'imageSearchProvider': {
        'category': 'general',
        'delivery': 'structured',
        'status': 'pending',
        'reasonKey': 'pending',
        'website': 'https://search.example/',
      },
      'i18n': {
        'defaultLocale': 'en',
        'locales': {
          'en': {'pending': 'Awaiting verification'},
        },
      },
    },
    logic: "if(op=='imageSearch')return {'unexpectedDispatch':true};",
  );
  return {
    'publisher': publisher,
    'key': base64Encode((await pair.extractPublicKey()).bytes),
    'packages': wire,
    'shelf': shelf,
    'list': list,
  };
}
