#!/usr/bin/env python3
"""Real OS URL delivery into a terminated simulator app; UI test confirms destination."""
import os
import json
import signal
import subprocess
import sys
import time
from pathlib import Path

root = Path(__file__).resolve().parents[1]
device = os.environ.get('SIMULATOR', '75357395-546A-4BF5-AB25-5C9BCF59609B')
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '-j'], text=True))
runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-27-2'
matches = [
    candidate for candidate in devices['devices'].get(runtime, [])
    if candidate.get('udid') == device
    and candidate.get('name') == 'Marsa iPhone 17'
    and candidate.get('isAvailable', False)
]
if len(matches) != 1:
    raise RuntimeError('Expected the approved iPhone 17 simulator "Marsa iPhone 17" on iOS 27.2; check its availability and UDID.')
result = root / f'Artifacts/M0-deep-link-{int(time.time())}.xcresult'
log = root / 'Artifacts/deep-link-test.log'
session = os.environ.get('MADAR_SESSION_ID') or os.environ.get('CODEX_SESSION_ID') or os.environ.get('CODEX_THREAD_ID')
command = ['xcodebuild', '-project', 'Madar.xcodeproj', '-scheme', 'Madar', '-destination', f'platform=iOS Simulator,id={device}', '-resultBundlePath', str(result), '-only-testing:MadarUITests/FoundationUITests/testColdSettingsLinkOpenedByOS', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGNING_ALLOWED=YES', 'test']
if session:
    command = [sys.executable, str(root / 'scripts/session-cleanup.py'), 'run', '--session', session, '--', *command]
else:
    command[1:1] = ['-derivedDataPath', 'DerivedData']
environment = dict(os.environ, TEST_RUNNER_MADAR_TEST_EXTERNAL_LINK='1')
with log.open('w') as output:
    process = subprocess.Popen(command, cwd=root, env=environment, stdout=output,
                               stderr=subprocess.STDOUT, start_new_session=True)
    deadline = time.monotonic() + 180
    delivered = False
    try:
        while process.poll() is None:
            if not delivered and 'MADAR_DEEP_LINK_READY' in log.read_text():
                subprocess.run(['xcrun', 'simctl', 'openurl', device, 'madar://settings/core/core.theme'], check=True)
                delivered = True
            if time.monotonic() > deadline:
                raise TimeoutError(f'URL delivery test: {log}')
            time.sleep(0.1)
    finally:
        if process.poll() is None or process.returncode != 0:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                process.wait(timeout=25)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait()
    assert delivered and process.returncode == 0, f'URL test failed or skipped; inspect {log}'
print(f'Cold URL delivery passed: {result}')
