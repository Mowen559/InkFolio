const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const output = fs.mkdtempSync(path.join(os.tmpdir(), 'deepcloud-java-contract-'));
try {
  const mainJava = path.join(root, 'android/app/src/main/java');
  const relative = 'com/deepcloud/app/deepcloud_mobile/java/';
  execFileSync('javac', [
    '-encoding', 'UTF-8',
    '-sourcepath', mainJava,
    '-d', output,
    path.join(mainJava, 'com/deepcloud/hiker/NativeJavaSupport.java'),
    path.join(mainJava, 'com/deepcloud/hiker/EnhancedJavaCalls.java'),
    path.join(mainJava, relative, 'JavaReflectionSession.java'),
    path.join(root, 'android/app/src/test/java', relative, 'JavaReflectionContract.java'),
  ], { stdio: 'inherit' });
  execFileSync('java', ['-cp', output, 'com.deepcloud.app.deepcloud_mobile.java.JavaReflectionContract'], { stdio: 'inherit' });
} finally {
  if (path.dirname(output) === os.tmpdir() && path.basename(output).startsWith('deepcloud-java-contract-')) fs.rmSync(output, { recursive: true, force: true });
}
