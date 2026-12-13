#!/usr/bin/env python3
"""The Patchgram backend's endpoints and keys, taken from the build configuration.

The build configuration JSON (`--configurationPath`) carries a "patchgram" object beside api_id and
api_hash. `resolve_configuration` renders it into `PatchgramBuildConfiguration.swift` in the
configuration repository, which TelegramCore compiles as one of its sources, so no host, key or
API route of a particular backend is written in the source tree.

Run directly to render the file for a host test:
    python3 build-system/Make/PatchgramConfiguration.py <configuration.json> <output.swift>
"""

import base64
import json
import os
import re
import sys

STRING_KEYS = [
    # key, Swift name, kind
    ('api_origin', 'apiOrigin', 'https_origin'),
    ('api_client_key', 'apiClientKey', 'token'),
    ('website_url', 'websiteURL', 'https_origin'),
    ('downloader_url', 'downloaderURL', 'https_url'),
    ('downloader_api_key', 'downloaderAPIKey', 'token'),
    ('premium_root_public_key', 'premiumRootPublicKey', 'ed25519_key'),
]

LIST_KEYS = [
    ('api_pinned_domains', 'apiPinnedDomains'),
    ('ws_proxy_domains', 'wsProxyDomains'),
]

# Paths below the API origin. A "prefix" ends with a slash; everything else does not.
ROUTE_KEYS = [
    ('verification_snapshot', 'verificationSnapshot'),
    ('transport_socket', 'transportSocket'),
    ('review_prefix', 'reviewPrefix'),
    ('crash_devices', 'crashDevices'),
    ('usage_examples', 'usageExamples'),
    ('settings_profiles', 'settingsProfiles'),
    ('proxy_domains', 'proxyDomains'),
    ('hidden_gifts', 'hiddenGifts'),
    ('premium_plans', 'premiumPlans'),
    ('premium_badges', 'premiumBadges'),
    ('premium_challenges', 'premiumChallenges'),
    ('premium_sessions', 'premiumSessions'),
    ('premium_manifest', 'premiumManifest'),
    ('premium_entitlement_prefix', 'premiumEntitlementPrefix'),
    ('premium_redo_layout', 'premiumRedoLayout'),
    ('premium_registration', 'premiumRegistration'),
    ('premium_appstore_redeem', 'premiumAppStoreRedeem'),
    ('premium_appstore_claims_prefix', 'premiumAppStoreClaimsPrefix'),
    ('call_sounds_snapshot', 'callSoundsSnapshot'),
    ('notification_sounds_snapshot', 'notificationSoundsSnapshot'),
    ('redo_models_granted_prefix', 'redoModelsGrantedPrefix'),
]

_SAFE = re.compile(r'^[A-Za-z0-9._~:/?#\[\]@!$&\'()*+,;=%-]*$')
_DOMAIN = re.compile(r'^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$')
_ROUTE = re.compile(r'^/[a-z0-9._~/-]*$')


class PatchgramConfigurationError(Exception):
    pass


def _fail(path, message):
    raise PatchgramConfigurationError('{}: "patchgram".{}'.format(path, message))


def _validate_string(path, key, kind, value):
    if not isinstance(value, str):
        _fail(path, '{} must be a string'.format(key))
    if not _SAFE.match(value):
        _fail(path, '{} contains characters that are not allowed in a URL or key'.format(key))
    if kind == 'https_origin':
        if not re.match(r'^https://[a-z0-9.-]+(:[0-9]+)?$', value):
            _fail(path, '{} must be an https origin without a path or a trailing slash, e.g. https://api.example.com'.format(key))
    elif kind == 'https_url':
        if not re.match(r'^https://[a-z0-9.-]+(:[0-9]+)?/', value):
            _fail(path, '{} must be an https URL ending with a path, e.g. https://downloader.example.com/'.format(key))
    elif kind == 'ed25519_key':
        try:
            raw = base64.b64decode(value, validate=True)
        except Exception:
            _fail(path, '{} must be base64'.format(key))
        if len(raw) != 32:
            _fail(path, '{} must be a raw 32-byte Ed25519 public key in base64'.format(key))


def patchgram_configuration_from_dict(configuration, path):
    block = configuration.get('patchgram')
    if not isinstance(block, dict):
        raise PatchgramConfigurationError(
            '{}: the build configuration has no "patchgram" object (the backend\'s endpoints and keys). '
            'Copy the one in build-system/template_minimal_development_configuration.json and fill in your backend.'.format(path)
        )
    known = set(k for k, _, _ in STRING_KEYS) | set(k for k, _ in LIST_KEYS) | {'routes'}
    unknown = sorted(set(block.keys()) - known)
    if unknown:
        _fail(path, 'has unknown keys: {}'.format(', '.join(unknown)))

    result = {'strings': [], 'lists': [], 'routes': []}
    for key, name, kind in STRING_KEYS:
        if key not in block:
            _fail(path, '{} is missing'.format(key))
        _validate_string(path, key, kind, block[key])
        result['strings'].append((name, block[key]))
    for key, name in LIST_KEYS:
        value = block.get(key)
        if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
            _fail(path, '{} must be a list of strings'.format(key))
        for item in value:
            if not _DOMAIN.match(item):
                _fail(path, '{} has an entry that is not a lowercase domain name: {}'.format(key, item))
        result['lists'].append((name, value))

    routes = block.get('routes')
    if not isinstance(routes, dict):
        _fail(path, 'routes must be an object')
    unknown_routes = sorted(set(routes.keys()) - set(k for k, _ in ROUTE_KEYS))
    if unknown_routes:
        _fail(path, 'routes has unknown keys: {}'.format(', '.join(unknown_routes)))
    for key, name in ROUTE_KEYS:
        value = routes.get(key)
        if not isinstance(value, str) or not _ROUTE.match(value) or '//' in value:
            _fail(path, 'routes.{} must be a path such as /v1/example'.format(key))
        if key.endswith('_prefix') != value.endswith('/'):
            _fail(path, 'routes.{} must {}end with a slash'.format(key, '' if key.endswith('_prefix') else 'not '))
        result['routes'].append((name, value))
    return result


def _swift_string(value):
    # Every value passed _SAFE, so it holds no quote, backslash or newline.
    return '"{}"'.format(value)


def render_swift(configuration):
    lines = [
        '// Generated by build-system/Make/PatchgramConfiguration.py from the build configuration\'s',
        '// "patchgram" object. Do not edit: change the configuration and build again.',
        '',
        '/// The Patchgram backend this build talks to: its endpoints, routes and keys.',
        'public enum PatchgramBuildConfiguration {',
    ]
    for name, value in configuration['strings']:
        lines.append('    public static let {}: String = {}'.format(name, _swift_string(value)))
    for name, value in configuration['lists']:
        lines.append('    public static let {}: [String] = [{}]'.format(name, ', '.join(_swift_string(v) for v in value)))
    lines.append('')
    lines.append('    /// Paths below `apiOrigin`.')
    lines.append('    public enum Routes {')
    for name, value in configuration['routes']:
        lines.append('        public static let {}: String = {}'.format(name, _swift_string(value)))
    lines.append('    }')
    lines.append('}')
    return '\n'.join(lines) + '\n'


def write_patchgram_configuration(configuration_path, output_path):
    with open(configuration_path) as file:
        configuration = json.load(file)
    source = render_swift(patchgram_configuration_from_dict(configuration, configuration_path))
    if os.path.exists(output_path):
        with open(output_path) as file:
            if file.read() == source:
                return
    with open(output_path, 'w') as file:
        file.write(source)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        print('usage: PatchgramConfiguration.py <configuration.json> <output.swift>')
        sys.exit(2)
    try:
        write_patchgram_configuration(sys.argv[1], sys.argv[2])
    except PatchgramConfigurationError as error:
        print(error)
        sys.exit(1)
