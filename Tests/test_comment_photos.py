"""Production attachment requests, draft transitions and Apple ImageIO preparation."""
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / 'RepoPocket' / name).read_text(encoding='utf-8')


def common_source():
    github = read('GitHub.swift')
    home = read('HomeCommunityModels.swift')
    models = read('NativeRepositoryModels.swift')
    comments = read('CommunityModels.swift')
    return '\n'.join([
        'import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif',
        github[github.index('struct AppError:'):github.index('enum CredentialStore')],
        read('RepositoryInput.swift'), read('PhotoLibrarySelection.swift'), read('CommentPhotoAttachment.swift'),
        models.split('enum WorkflowRunActionTarget:', 1)[0].split('struct WorkflowRunActionTarget:', 1)[0],
        'enum WorkflowTime { static func date(_ value: String?) -> Date? { nil } }',
        home[home.index('enum CollaborationDraftRules'):home.index('enum PersonalIssueFilter')],
        home[home.index('struct CommentReplyContext:'):],
        github[github.index('struct User:'):github.index('struct RepoAccess:')],
        comments[comments.index('struct CollaborationComment:'):comments.index('struct CommunityProfile:')],
        read('OfficialUpdateRedirectPolicy.swift'),
    ])


@unittest.skipUnless(shutil.which('swiftc'), 'requires Swift')
class CommentPhotoBehavior(unittest.TestCase):
    def test_native_upload_requests_permission_retry_cancellation_and_reply(self):
        github = read('GitHub.swift')
        fixture = (ROOT / 'Tests/Fixtures/CommentPhotoHarness.swift').read_text(encoding='utf-8')
        replacements = {
            '// PRODUCTION_COMMON': common_source(),
            '// PRODUCTION_REQUEST': github[github.index('    static func component('):github.index('    // Public official update metadata')],
            '// PRODUCTION_CHECK': github[github.index('    private func ensureActiveAccount()'):github.index('    private func operation(')],
            '// PRODUCTION_UPLOAD': github.split('    // BEGIN CommentPhoto transport\n', 1)[1].split('    // END CommentPhoto transport', 1)[0],
            '// PRODUCTION_MUTATE': '    func communityMutate(' + github.split('    func communityMutate(', 1)[1].split('    func communityStarDates(', 1)[0],
            '// PRODUCTION_DRAFT': read('CollaborationPhotoDraft.swift').replace('import Combine', ''),
        }
        for marker, source in replacements.items():
            self.assertEqual(fixture.count(marker), 1)
            fixture = fixture.replace(marker, source)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            source = path / 'CommentPhotoFixture.swift'
            source.write_text(fixture, encoding='utf-8')
            executable = path / 'comment-photos'
            subprocess.run(['swiftc', '-parse-as-library', str(source), '-o', str(executable)], check=True)
            subprocess.run([str(executable)], check=True, timeout=45)

    @unittest.skipUnless(platform.system() == 'Darwin', 'ImageIO execution requires macOS')
    def test_imageio_original_bytes_conversion_orientation_and_limits(self):
        fixture = (ROOT / 'Tests/Fixtures/CommentPhotoImageIOHarness.swift').read_text(encoding='utf-8')
        source = '\n'.join([
            'import Foundation\nimport ImageIO\nimport UniformTypeIdentifiers',
            'struct AppError: LocalizedError { let text: String; var errorDescription: String? { text } }',
            read('PhotoLibrarySelection.swift'), read('CommentPhotoAttachment.swift'), read('CommentPhotoPreparation.swift'), fixture,
        ])
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            swift = path / 'ImageIOFixture.swift'
            swift.write_text(source, encoding='utf-8')
            executable = path / 'comment-photo-imageio'
            subprocess.run(['swiftc', '-parse-as-library', str(swift), '-o', str(executable)], check=True)
            subprocess.run([str(executable)], check=True, timeout=60)


if __name__ == '__main__':
    unittest.main()
