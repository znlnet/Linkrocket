"""Offline checks. Never read repository credentials or access a keychain."""
import json
import os
from pathlib import Path
import secrets
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release
from signing import Identity, setup_info, release_seed


class SigningTests(unittest.TestCase):
    def test_continuity(self):
        seed = secrets.token_bytes(32)
        first = Identity(seed)
        second = Identity(seed)
        self.assertEqual(first.trust, second.trust)
        self.assertEqual(set(first.trust), {'sparkleEd25519', 'certificateSHA256'})
        with tempfile.TemporaryDirectory() as temp, patch.object(release, 'VERSION', '0.2.9'):
            p = Path(temp)/release.TRUST
            with self.assertRaises(FileNotFoundError):
                release.check_identity(second, 'linkrocket-v0.2.8', p)
            p.write_text(json.dumps(first.trust))
            release.check_identity(second, 'linkrocket-v0.2.8', p)
            for field in first.trust:
                changed = dict(first.trust)
                changed[field] = Identity(secrets.token_bytes(32)).trust[field]
                p.write_text(json.dumps(changed))
                with self.assertRaises(ValueError):
                    release.check_identity(second, 'linkrocket-v0.2.8', p)
            p.write_text(json.dumps(first.trust))
            with self.assertRaises(ValueError):
                release.check_identity(second, 'linkrocket-v0.2.9', p)

    def test_bootstrap_only_once(self):
        identity = Identity(secrets.token_bytes(32))
        with tempfile.TemporaryDirectory() as temp:
            p = Path(temp)/release.TRUST
            with patch.object(release, 'VERSION', '0.2.8'):
                release.check_identity(identity, 'linkrocket-v0.2.7', p)
            with patch.object(release, 'VERSION', '0.2.9'):
                with self.assertRaises(FileNotFoundError):
                    release.check_identity(identity, 'linkrocket-v0.2.7', p)

    def test_manual_only(self):
        info = {}
        setup_info(info, 'https://example.invalid/appcast.xml', Identity(secrets.token_bytes(32)).public)
        for key in ('SUEnableAutomaticChecks', 'SUAutomaticallyUpdate', 'SUAllowsAutomaticUpdates',
                    'SUEnableSystemProfiling', 'SUEnableJavaScript', 'SUAllowsKeyRotationBeforeExtraction'):
            self.assertIs(info[key], False)
        for key in ('SURequireSignedFeed', 'SURequireFeedBundleIdentifier', 'SUVerifyUpdateBeforeExtraction'):
            self.assertIs(info[key], True)

    def test_missing_or_invalid_secret(self):
        for value in ('', 'bogus', '0'*64, 'z'*64):
            with patch.dict(os.environ, {'LINKROCKET_RELEASE_SEED': value}):
                with self.assertRaises(ValueError):
                    release_seed()
                self.assertNotIn('LINKROCKET_RELEASE_SEED', os.environ)


if __name__ == '__main__':
    unittest.main()
