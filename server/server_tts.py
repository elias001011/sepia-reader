"""Optional server-side Supertonic 3 or tiny-voca inference.

Install assets explicitly: python3 server_tts.py --install /path/to/models
Model licenses are downloaded with the weights.
"""
import argparse
import hashlib
from functools import lru_cache
from http.client import IncompleteRead
import importlib.util
import io
import json
import math
import os
import shutil
from pathlib import Path
import threading
import time
import urllib.request
import wave

ROOT = Path(__file__).resolve().parent
# Interface version main.py checks before calling into this module.
# Bump when a signature main.py relies on changes; main.py then
# reports TTS unavailable instead of exploding inside a route when
# an old bundle sits next to a new main.py (the updater swaps only
# main.py + web/). Bundles predating this marker are treated as the
# legacy interface main.py still speaks.
API_VERSION = 1
LANGUAGES = ('en ko ja ar bg cs da de el es et fi fr hi hr hu id it lt lv nl pl pt ro ru sk sl sv tr uk vi').split()
_MODEL = None
_STYLES = None
_DIRECTORY = None
_LOCK = threading.Lock()

class TtsError(ValueError):
    def __init__(self, code, status=400):
        super().__init__(code)
        self.status = status


SUPERTONIC = 'supertonic'
TINY_VOCA = 'tiny-voca'
MODELS = {
    SUPERTONIC: {
        'name': 'Supertonic 3',
        'languages': LANGUAGES,
        'voices': (
            {'id': 'M2', 'name': 'Supertonic 3 M2', 'locale': 'pt'},
            {'id': 'M1', 'name': 'Supertonic 3 M1', 'locale': 'pt'},
        ),
    },
    TINY_VOCA: {
        'name': 'tiny-voca PT-BR',
        'languages': ['pt'],
        'voices': (
            {'id': 'F', 'name': 'tiny-voca F', 'locale': 'pt-BR'},
            {'id': 'M', 'name': 'tiny-voca M', 'locale': 'pt-BR'},
        ),
    },
}


def configured_model():
    return os.environ.get('SEPIA_TTS_MODEL', SUPERTONIC)


@lru_cache(maxsize=len(MODELS))
def manifest(model=SUPERTONIC):
    return json.loads((ROOT / f'{model}-model.json').read_text())


def capabilities(directory, enabled, *, model=None):
    model = model or configured_model()
    info = MODELS.get(model)
    result = {'enabled': False, 'available': False, 'model': model,
              'languages': [], 'voices': []}
    if info is None:
        return dict(result, reason='invalid-model')
    result.update(model=info['name'], languages=info['languages'], voices=info['voices'])
    if not directory:
        return dict(result, reason='not-configured')
    if any(importlib.util.find_spec(name) is None for name in ['numpy', 'onnxruntime']):
        return dict(result, reason='missing-runtime')
    if model == TINY_VOCA and shutil.which('espeak-ng') is None:
        return dict(result, reason='missing-runtime')
    try:
        folder = Path(directory)
        if any(not (folder / f['path']).is_file() or (folder / f['path']).stat().st_size != f['actual_size'] for f in manifest(model)):
            return dict(result, reason='missing-models')
    except (OSError, ValueError, KeyError):
        return dict(result, reason='missing-models')
    return dict(result, available=True, enabled=bool(enabled), reason=None if enabled else 'disabled')


def unload():
    """Release loaded ONNX runtimes so model switches/removals do not leak RAM."""
    global _MODEL, _STYLES, _DIRECTORY
    with _LOCK:
        _MODEL = None
        _STYLES = None
        _DIRECTORY = None
        _load_tiny_voca.cache_clear()


def _load(directory):
    global _MODEL, _STYLES, _DIRECTORY
    if _MODEL is not None and _DIRECTORY == directory:
        return _MODEL, _STYLES
    # Drop any cached tiny-voca session before allocating Supertonic ONNX sessions.
    _load_tiny_voca.cache_clear()
    import onnxruntime as ort
    from vendor import supertonic as helper
    opts = ort.SessionOptions()
    opts.intra_op_num_threads = max(1, min(8, int(os.environ.get('SEPIA_TTS_THREADS', '2'))))
    opts.inter_op_num_threads = 1
    opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    folder = Path(directory)
    onnx = str(folder / 'onnx')
    class BoundedTts(helper.TextToSpeech):
        def sample_noisy_latent(self, duration):
            import numpy as np
            if not np.isfinite(duration).all() or (duration <= 0).any() or (duration > 90).any():
                raise TtsError('invalid-audio-duration', 422)
            # Deterministic latent noise keeps voice delivery consistent across
            # consecutive chunks instead of shifting timbre randomly.
            bsz = len(duration)
            wav_len_max = duration.max() * self.sample_rate
            wav_lengths = (duration * self.sample_rate).astype(np.int64)
            chunk_size = self.base_chunk_size * self.chunk_compress_factor
            latent_len = int((wav_len_max + chunk_size - 1) // chunk_size)
            latent_dim = self.ldim * self.chunk_compress_factor
            rng = np.random.default_rng(42)
            noisy_latent = rng.standard_normal((bsz, latent_dim, latent_len), dtype=np.float32)
            latent_mask = helper.get_latent_mask(
                wav_lengths, self.base_chunk_size, self.chunk_compress_factor
            )
            return noisy_latent * latent_mask, latent_mask
    model = BoundedTts(helper.load_cfgs(onnx), helper.load_text_processor(onnx),
        *helper.load_onnx_all(onnx, opts, ['CPUExecutionProvider']))
    styles = {name: helper.load_voice_style([str(folder / 'voice_styles' / (name + '.json'))]) for name in ['M1', 'M2']}
    _MODEL, _STYLES, _DIRECTORY = model, styles, directory
    return model, styles


@lru_cache(maxsize=1)
def _load_tiny_voca(directory):
    global _MODEL, _STYLES, _DIRECTORY
    # Drop any cached Supertonic sessions before loading tiny-voca.
    _MODEL, _STYLES, _DIRECTORY = None, None, None
    from vendor.tiny_voca_ptbr import Voice
    return Voice(Path(directory) / 'model' / 'tiny-voca-ptbr.onnx')


def validate_request(payload, model=SUPERTONIC):
    if not isinstance(payload, dict):
        raise TtsError('expected-object')
    voice_ids = tuple(voice['id'] for voice in MODELS[model]['voices'])
    text, voice, language, speed = (payload.get('text'), payload.get('voice', voice_ids[0]),
        payload.get('language', 'pt'), payload.get('speed', 1))
    if not isinstance(text, str) or not text.strip() or len(text) > 1200:
        raise TtsError('text-must-contain-1-to-1200-characters')
    languages = ('pt', 'pt-BR') if model == TINY_VOCA else LANGUAGES
    if voice not in voice_ids or language not in languages:
        raise TtsError('invalid-voice-or-language')
    if isinstance(speed, bool) or not isinstance(speed, (int, float)) or not math.isfinite(speed) or not .5 <= speed <= 2:
        raise TtsError('invalid-speed')
    return text, voice, language, float(speed)


def _utterances(directory, model, text, voice, language, speed):
    if model == TINY_VOCA:
        from vendor.tiny_voca_ptbr.text import NothingToPronounce
        from vendor.tiny_voca_ptbr.voice import sentences
        engine = _load_tiny_voca(directory)

        def chunks():
            for chunk in sentences(text):
                try:
                    yield engine.speak(chunk, voice=voice, speed=speed)[0]
                except NothingToPronounce:
                    continue

        return engine.sample_rate, chunks()

    from vendor import supertonic as helper
    engine, styles = _load(directory)

    def chunks():
        for chunk in helper.chunk_text(text, max_len=120 if language in ('ja', 'ko') else 300):
            samples, _ = engine._infer([chunk], [language], styles[voice], total_step=8, speed=speed)
            # The duration predictor sizes the latent, but the final vocoder
            # frame can still contain speech beyond that estimate.
            yield samples[0]

    return engine.sample_rate, chunks()


def synthesize(directory, payload, *, model=None):
    model = model or configured_model()
    if model not in MODELS:
        raise TtsError('invalid-model', 503)
    text, voice, language, speed = validate_request(payload, model)
    # No waiting queue: one active synthesis, independent of the library lock.
    if not _LOCK.acquire(blocking=False):
        raise TtsError('tts-busy', 429)
    try:
        import numpy as np
        rate, utterances = _utterances(directory, model, text, voice, language, speed)
        # A short tail only. Some vocoders still have speech in the last
        # frame after the duration estimate; this is not a pause between
        # sentences. The client starts the next piece when playback ends.
        tail = np.zeros(int(rate * .04), dtype=np.float32)
        parts = []
        total = 0
        for audio in utterances:
            if not audio.size or not np.isfinite(audio).all():
                raise TtsError('invalid-audio', 422)
            total += audio.size
            if total > rate * 120:
                raise TtsError('audio-too-long', 413)
            parts.extend([audio, tail])
        if not total:
            raise TtsError('empty-audio', 422)
        audio = np.concatenate(parts)
        peak = float(np.abs(audio).max())
        if peak > .98:
            audio *= .98 / peak
        output = io.BytesIO()
        with wave.open(output, 'wb') as wav:
            wav.setnchannels(1)
            wav.setsampwidth(2)
            wav.setframerate(rate)
            wav.writeframes((audio.clip(-1, 1) * 32767).astype('<i2').tobytes())
        return output.getvalue()
    finally:
        _LOCK.release()


def install(directory, model=SUPERTONIC):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    def digest(path):
        hasher = hashlib.sha256()
        with path.open('rb') as f:
            for chunk in iter(lambda: f.read(256 * 1024), b''):
                hasher.update(chunk)
        return hasher.hexdigest()
    for entry in manifest(model):
        target = directory / entry['path']
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_file() and target.stat().st_size == entry['actual_size'] and digest(target) == entry['sha256']:
            continue
        temp = target.with_name(target.name + '.part')
        url = f"https://huggingface.co/{entry['repo']}/resolve/{entry['revision']}/{entry['path']}"
        for attempt in range(3):
            try:
                with urllib.request.urlopen(url, timeout=60) as response, temp.open('wb') as f:
                    size = 0
                    while chunk := response.read(256 * 1024):
                        size += len(chunk)
                        if size > entry['actual_size']:
                            raise ValueError('model exceeds expected size')
                        f.write(chunk)
                if size != entry['actual_size'] or digest(temp) != entry['sha256']:
                    raise ValueError('model checksum mismatch')
                temp.replace(target)
                break
            except (OSError, EOFError, IncompleteRead):
                if attempt == 2:
                    raise
                time.sleep(2 ** attempt)
            finally:
                temp.unlink(missing_ok=True)
        print('Installed:', entry['path'], flush=True)
    print('Model ready. License:', directory / 'LICENSE')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--install', required=True, metavar='MODEL_DIRECTORY')
    parser.add_argument('--model', choices=MODELS, default=SUPERTONIC)
    arguments = parser.parse_args()
    install(arguments.install, arguments.model)
