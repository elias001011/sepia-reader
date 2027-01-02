"""On-demand model and runtime installation for the optional speech server."""
from functools import lru_cache
import importlib
import json
import os
from pathlib import Path
import shutil
import site
import subprocess
import sys
import threading

import server_tts as backend

# See server_tts.API_VERSION: checked by main.py before use.
API_VERSION = 1


@lru_cache(maxsize=1)
def manager(data_dir):
    return TtsManager(Path(data_dir) / 'tts')


class TtsManager:
    def __init__(self, root):
        self.root = root
        self._lock = threading.Lock()
        self._job = None

    @property
    def _termux(self):
        return bool(os.environ.get('TERMUX_VERSION') or
                    os.environ.get('PREFIX', '').endswith('com.termux/files/usr'))

    @property
    def _site_packages(self):
        if os.name == 'nt':
            return self.root / 'runtime' / 'Lib' / 'site-packages'
        return self.root / 'runtime' / 'lib' / f'python{sys.version_info.major}.{sys.version_info.minor}' / 'site-packages'

    def load_runtime(self):
        path = self._site_packages
        if path.is_dir() and str(path) not in sys.path:
            site.addsitedir(str(path))
            importlib.invalidate_caches()

    def _manual(self):
        return backend.configured_model(), os.environ.get('SEPIA_TTS_MODEL_DIR', '')

    def _installed(self, model, path):
        if not path:
            return False
        try:
            files = ((Path(path) / entry['path'], entry['actual_size'])
                     for entry in backend.manifest(model))
            return all(file.is_file() and file.stat().st_size == size for file, size in files)
        except OSError:
            return False

    def _path(self, model):
        managed = self.root / model
        if self._installed(model, managed):
            return str(managed)
        manual_model, manual_dir = self._manual()
        return manual_dir if model == manual_model else str(managed)

    def resolve(self):
        try:
            active = json.loads((self.root / 'active.json').read_text())['model']
        except (OSError, ValueError, KeyError, TypeError):
            return self._manual()
        if not isinstance(active, str) or active not in backend.MODELS:
            return self._manual()
        return active, self._path(active)

    def status(self, enabled):
        self.load_runtime()
        active, _ = self.resolve()
        with self._lock:
            job = self._job.copy() if self._job else None
            models = []
            for model, info in backend.MODELS.items():
                path = self._path(model)
                installed = self._installed(model, path)
                capabilities = backend.capabilities(path, enabled, model=model) if installed else {}
                models.append({
                    'id': model, 'name': info['name'],
                    'voices': [voice['id'] for voice in info['voices']],
                    'bytes': sum(f['actual_size'] for f in backend.manifest(model)),
                    'installed': installed,
                    'ready': capabilities.get('available', False),
                    'active': enabled and active == model and capabilities.get('available', False),
                    'removable': installed and Path(path) == self.root / model,
                    'needsEspeak': model == backend.TINY_VOCA and not self._termux and shutil.which('espeak-ng') is None,
                })
        return {'models': models, 'job': job, 'enabled': enabled}

    def _run(self, args, log):
        subprocess.run(args, stdin=subprocess.DEVNULL, stdout=log,
                       stderr=subprocess.STDOUT, timeout=900, check=True)

    def _install_runtime(self, model, log):
        self.load_runtime()
        missing = [m for m in ('numpy', 'onnxruntime') if importlib.util.find_spec(m) is None]
        speech_missing = model == backend.TINY_VOCA and shutil.which('espeak-ng') is None
        if self._termux:
            packages = [f'python-{name}' for name in missing]
            if speech_missing:
                packages.append('espeak')
            if packages:
                self._run(['apt-get', 'install', '-y', '--no-install-recommends', *packages], log)
        else:
            if speech_missing:
                raise backend.TtsError('missing-espeak', 409)
            if missing:
                venv = self.root / 'runtime'
                python = venv / ('Scripts/python.exe' if os.name == 'nt' else 'bin/python')
                if not python.is_file():
                    self._run([sys.executable, '-m', 'venv', str(venv)], log)
                self._run([str(python), '-m', 'pip', 'install', '--only-binary=:all:',
                           '-r', str(backend.ROOT / 'requirements-tts.txt')], log)
                self.load_runtime()
        importlib.invalidate_caches()
        if any(importlib.util.find_spec(m) is None for m in ('numpy', 'onnxruntime')):
            raise backend.TtsError('runtime-install-failed', 503)
        if model == backend.TINY_VOCA and shutil.which('espeak-ng') is None:
            raise backend.TtsError('missing-espeak', 503)

    def load_and_install(self, model):
        self.root.mkdir(parents=True, exist_ok=True)
        with (self.root / 'install.log').open('wb') as log:
            self._install_runtime(model, log)
            with self._lock:
                self._job['phase'] = 'downloading'
            target = self._path(model)
            if not self._installed(model, target):
                backend.install(self.root / model, model)

    def _worker(self, model):
        error = None
        try:
            self.load_and_install(model)
        except backend.TtsError as problem:
            error = str(problem)
        except subprocess.SubprocessError:
            error = 'runtime-install-failed'
        except Exception as problem:
            print(f'Sépia TTS model install failed ({model}): {problem}', file=sys.stderr)
            error = 'model-install-failed'
        finally:
            with self._lock:
                self._job.update(phase='failed' if error else 'complete', error=error)

    def change(self, action, model, enabled):
        if not isinstance(model, str) or model not in backend.MODELS:
            raise backend.TtsError('invalid-model')
        with self._lock:
            if self._job and self._job['phase'] in ('runtime', 'downloading'):
                raise backend.TtsError('installation-in-progress', 429)
            if action == 'install':
                self._job = {'model': model, 'phase': 'runtime', 'error': None}
                threading.Thread(target=self._worker, args=(model,), daemon=True).start()
            elif action == 'activate':
                self.load_runtime()
                if not backend.capabilities(self._path(model), True, model=model)['available']:
                    raise backend.TtsError('model-not-ready', 409)
                self.root.mkdir(parents=True, exist_ok=True)
                temp = self.root / '.active.tmp'
                temp.write_text(json.dumps({'model': model}))
                temp.replace(self.root / 'active.json')
                if hasattr(backend, 'unload'):
                    backend.unload()
            elif action == 'remove':
                active, _ = self.resolve()
                if enabled and active == model:
                    raise backend.TtsError('model-active', 409)
                # Ensure no in-flight synthesis is reading weights before deletion.
                if hasattr(backend, 'unload'):
                    backend.unload()
                target = self.root / model
                if target.is_dir():
                    shutil.rmtree(target)
                if self._job and self._job['model'] == model:
                    self._job = None
            else:
                raise backend.TtsError('unknown-model-action')
