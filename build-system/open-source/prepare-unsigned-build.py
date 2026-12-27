#!/usr/bin/env python3
"""Prepares a device build that needs no Apple account and no secrets.

The Apple rules refuse a device build without a provisioning profile, so this writes, into the output directory:

- configuration.json: template_minimal_development_configuration.json with neutral values for its placeholders;
- codesigning/: a new self-signed certificate (password: CERTIFICATE_PASSWORD) and the profiles of
  build-system/fake-codesigning rewritten for the configuration's bundle id and team id (the originals are for
  Telegram's bundle id and expired on 2026-10-30).

The resulting .ipa installs only after it is signed again. With the placeholder api_id it cannot log in either.

A release build passes --secret-configuration NAME: the environment variable NAME holds a JSON object with the real
"api_id", "api_hash" and "patchgram" values. A "bundle_id" in it is ignored: every build of the open repository has the
release id of PLACEHOLDER_VALUES, whatever local configuration the secret was made from. On a GitHub runner every one
of the values is registered as a mask before anything else runs, since GitHub masks a secret only as a whole.
"""

import argparse
import datetime
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import urllib.parse

BUILD_SYSTEM_PATH = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
TEMPLATE_PATH = os.path.join(BUILD_SYSTEM_PATH, 'template_minimal_development_configuration.json')
sys.path.insert(0, os.path.join(BUILD_SYSTEM_PATH, 'Make'))
from PatchgramConfiguration import PatchgramConfigurationError, patchgram_configuration_from_dict

FAKE_PROFILES_PATH = os.path.join(BUILD_SYSTEM_PATH, 'fake-codesigning', 'profiles')

# LibreSSL: `security import` does not read the PKCS#12 encryption that OpenSSL 3 and newer write by default.
OPENSSL = '/usr/bin/openssl'

PLACEHOLDER_VALUES = {
    'bundle_id': 'cc.patchgram',
    'api_id': '1',
    'api_hash': '0' * 32,
    'team_id': 'UNSIGNED00',
}

# Not a secret: the key signs nothing but this build. macOS refuses to import a LibreSSL PKCS#12 with an empty password.
CERTIFICATE_PASSWORD = 'unsigned'

ORIGINAL_BUNDLE_ID = 'ph.telegra.Telegraph'
ORIGINAL_TEAM_ID = 'C67CF9S4VU'
VALIDITY_DAYS = 365


def openssl(*arguments, input=None):
    result = subprocess.run([OPENSSL, *arguments], input=input, capture_output=True)
    if result.returncode != 0:
        sys.exit('openssl {} failed:\n{}'.format(arguments[0], result.stderr.decode('utf-8', 'replace')))
    return result.stdout


SECRET_KEYS = {'api_id', 'api_hash', 'patchgram'}
# A shorter value would blank out unrelated parts of the log.
MINIMUM_MASK_LENGTH = 6


def strings_in(value):
    if isinstance(value, dict):
        value = list(value.values())
    if isinstance(value, list):
        return [string for item in value for string in strings_in(item)]
    return [str(value)]


def mask_values(configuration):
    masks = set()
    for value in strings_in(configuration):
        masks.add(value)
        # A URL also shows up in parts.
        masks.add(urllib.parse.urlsplit(value).hostname or value)
    for mask in sorted(masks):
        if len(mask) >= MINIMUM_MASK_LENGTH:
            print('::add-mask::' + mask.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A'))
    sys.stdout.flush()


def read_secret_configuration(variable):
    # Nothing here may print a value: the messages name keys only.
    try:
        configuration = json.loads(os.environ.get(variable, ''))
    except ValueError:
        sys.exit('{} is empty or is not valid JSON'.format(variable))
    if not isinstance(configuration, dict):
        sys.exit('{} must be a JSON object'.format(variable))
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        mask_values(configuration)
    configuration.pop('bundle_id', None)
    if set(configuration) != SECRET_KEYS:
        sys.exit('{} must have the keys api_id, api_hash and patchgram, and no others'.format(variable))
    for key, pattern in (('api_id', '[0-9]+'), ('api_hash', '[0-9a-f]{32}')):
        if not re.fullmatch(pattern, str(configuration[key])):
            sys.exit('{}: {} is malformed'.format(variable, key))
    try:
        patchgram_configuration_from_dict(configuration, variable)
    except PatchgramConfigurationError as error:
        sys.exit(str(error))
    return configuration


def write_configuration(output_path, secret_configuration):
    with open(TEMPLATE_PATH) as file:
        configuration = json.load(file)
    configuration.update(PLACEHOLDER_VALUES)
    configuration.update(secret_configuration)
    with open(output_path, 'w') as file:
        json.dump(configuration, file, indent=4)
    return configuration


def create_certificate(directory, certificates_path):
    key_path = os.path.join(directory, 'key.pem')
    certificate_path = os.path.join(directory, 'certificate.pem')
    request_path = os.path.join(directory, 'request.cnf')
    with open(request_path, 'w') as file:
        file.write('\n'.join([
            '[req]',
            'distinguished_name = subject',
            'x509_extensions = extensions',
            'prompt = no',
            '[subject]',
            'CN = Patchgram unsigned build',
            '[extensions]',
            'basicConstraints = critical, CA:false',
            'keyUsage = critical, digitalSignature',
            'extendedKeyUsage = critical, codeSigning',
        ]) + '\n')
    openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-days', str(VALIDITY_DAYS),
        '-config', request_path, '-keyout', key_path, '-out', certificate_path)
    openssl('pkcs12', '-export', '-inkey', key_path, '-in', certificate_path, '-passout', 'pass:' + CERTIFICATE_PASSWORD,
        '-name', 'Patchgram unsigned build', '-out', os.path.join(certificates_path, 'Unsigned.p12'))
    return key_path, certificate_path


def replace_identifiers(value, bundle_id, team_id):
    if isinstance(value, str):
        return value.replace(ORIGINAL_BUNDLE_ID, bundle_id).replace(ORIGINAL_TEAM_ID, team_id)
    if isinstance(value, list):
        return [replace_identifiers(item, bundle_id, team_id) for item in value]
    if isinstance(value, dict):
        return {key: replace_identifiers(item, bundle_id, team_id) for key, item in value.items()}
    return value


def write_profiles(configuration, key_path, certificate_path, directory, profiles_path):
    certificate = openssl('x509', '-in', certificate_path, '-outform', 'der')
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
    for name in sorted(os.listdir(FAKE_PROFILES_PATH)):
        if not name.endswith('.mobileprovision'):
            continue
        source = openssl('smime', '-inform', 'der', '-verify', '-noverify', '-in', os.path.join(FAKE_PROFILES_PATH, name))
        profile = replace_identifiers(plistlib.loads(source), configuration['bundle_id'], configuration['team_id'])
        profile['CreationDate'] = now
        profile['ExpirationDate'] = now + datetime.timedelta(days=VALIDITY_DAYS)
        profile['DeveloperCertificates'] = [certificate]
        profile['TeamName'] = 'Patchgram unsigned build'
        # Apple's signed copy of the original values, which no longer match.
        profile.pop('DER-Encoded-Profile', None)

        plist_path = os.path.join(directory, 'profile.plist')
        with open(plist_path, 'wb') as file:
            plistlib.dump(profile, file)
        openssl('smime', '-sign', '-binary', '-nodetach', '-outform', 'der', '-signer', certificate_path,
            '-inkey', key_path, '-in', plist_path, '-out', os.path.join(profiles_path, name))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('output', help='A directory that does not exist yet.')
    parser.add_argument('--secret-configuration', metavar='NAME',
        help='The environment variable with the real values (see above). Without it the build gets placeholders.')
    arguments = parser.parse_args()

    secret_configuration = read_secret_configuration(arguments.secret_configuration) if arguments.secret_configuration else {}

    certificates_path = os.path.join(arguments.output, 'codesigning', 'certs')
    profiles_path = os.path.join(arguments.output, 'codesigning', 'profiles')
    os.makedirs(arguments.output)
    os.makedirs(certificates_path)
    os.makedirs(profiles_path)

    configuration = write_configuration(os.path.join(arguments.output, 'configuration.json'), secret_configuration)
    with tempfile.TemporaryDirectory() as directory:
        key_path, certificate_path = create_certificate(directory, certificates_path)
        write_profiles(configuration, key_path, certificate_path, directory, profiles_path)
    print('Prepared {} for {}'.format(arguments.output, configuration['bundle_id']))


if __name__ == '__main__':
    main()
