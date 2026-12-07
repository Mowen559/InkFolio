const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const output = fs.mkdtempSync(path.join(os.tmpdir(), 'deepcloud-java-contract-'));
try {
  const relative = 'com/deepcloud/app/deepcloud_mobile/java/';
  execFileSync('javac', ['-d', output,
    path.join(root, 'android/app/src/main/java', relative, 'JavaReflectionSession.java'),
    path.join(root, 'android/app/src/test/java', relative, 'JavaReflectionContract.java')], { stdio: 'inherit' });
  execFileSync('java', ['-cp', output, 'com.deepcloud.app.deepcloud_mobile.java.JavaReflectionContract'], { stdio: 'inherit' });
} finally {
  if (path.dirname(output) === os.tmpdir() && path.basename(output).startsWith('deepcloud-java-contract-')) fs.rmSync(output, { recursive: true, force: true });
}
