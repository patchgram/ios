#!/usr/bin/env python3
"""Prepares a device build that needs no Apple account and no secrets.

The Apple rules refuse a device build without a provisioning profile, so this writes, into the output directory:

- configuration.json: template_minimal_development_configuration.json with neutral values for its placeholders;
- codesigning/: a new self-signed certificate (password: CERTIFICATE_PASSWORD) and the profiles of
  build-system/fake-codesigning rewritten for the configuration's bundle id and team id (the originals are for
  Telegram's bundle id and expired on 2026-10-30).

The resulting .ipa installs only after it is signed again. With the placeholder api_id it cannot log in either.
"""

import argparse
import datetime
import json
import os
import plistlib
import subprocess
import sys
import tempfile

BUILD_SYSTEM_PATH = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
TEMPLATE_PATH = os.path.join(BUILD_SYSTEM_PATH, 'template_minimal_development_configuration.json')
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


def write_configuration(output_path):
    with open(TEMPLATE_PATH) as file:
        configuration = json.load(file)
    configuration.update(PLACEHOLDER_VALUES)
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
    arguments = parser.parse_args()

    certificates_path = os.path.join(arguments.output, 'codesigning', 'certs')
    profiles_path = os.path.join(arguments.output, 'codesigning', 'profiles')
    os.makedirs(arguments.output)
    os.makedirs(certificates_path)
    os.makedirs(profiles_path)

    configuration = write_configuration(os.path.join(arguments.output, 'configuration.json'))
    with tempfile.TemporaryDirectory() as directory:
        key_path, certificate_path = create_certificate(directory, certificates_path)
        write_profiles(configuration, key_path, certificate_path, directory, profiles_path)
    print('Prepared {} for {}'.format(arguments.output, configuration['bundle_id']))


if __name__ == '__main__':
    main()
