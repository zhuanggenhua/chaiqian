"""Validate the shared WAV bank before importing into /Game/Finish/Resonance.

Run as a normal Python script for preflight only, or via UE's PythonScript
commandlet to import. A missing or renamed key fails before any asset changes.
"""
import hashlib
import json
import re
import wave
from pathlib import Path

try:
    import unreal as ue
except ModuleNotFoundError:
    ue = None


def inspect_bank(project):
    root = project / "SourceArt/Finish/Resonance"
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8-sig"))
    if manifest["version"] != 1 or manifest["sampleRate"] != 48000:
        raise ValueError("Expected version 1, 48000 Hz")
    contract = (project / "Source/MechaMayhem/Presentation/Resonance.inl").read_text(encoding="utf-8")
    clips = re.findall(r'^CANTON_SFX\(\w+, "([a-zA-Z0-9_]+)", (true|false),', contract, re.M)
    expected = {key: flag == "true" for key, flag in clips}
    records = manifest["sounds"]
    actual = {x["id"]: x["loop"] for x in records}
    if not clips or len(expected) != len(clips) or len(records) != len(actual) or expected != actual:
        raise ValueError(f"Invalid or duplicate sound contract. Differences: {expected.items() ^ actual.items()}")
    result = {}
    for key, looping in expected.items():
        path = root / (key + ".wav")
        with wave.open(str(path), "rb") as source:
            if (source.getframerate(), source.getnchannels(), source.getsampwidth()) != (48000, 1, 2):
                raise ValueError(f"Expected 48 kHz mono PCM16: {path}")
            frames = source.getnframes()
            if frames < 1 or len(source.readframes(frames)) != 2 * frames:
                raise ValueError(f"Empty or truncated wave: {path}")
        result[key] = (path, looping, frames / 48000, hashlib.sha256(path.read_bytes()).hexdigest())
    return result


def import_bank(bank):
    dest = "/Game/Finish/Resonance"
    lib = ue.EditorAssetLibrary
    tag = "Canton.SourceSHA256"
    tasks = []
    for key, (path, looping, duration, digest) in bank.items():
        target = f"{dest}/{key}"
        exists = lib.does_asset_exist(target)
        if exists and lib.get_metadata_tag(lib.load_asset(target), tag) == digest:
            continue
        task = ue.AssetImportTask()
        task.filename = str(path)
        task.destination_path = dest
        task.automated = True
        task.replace_existing = exists
        task.save = False
        tasks.append(task)
    if tasks:
        ue.AssetToolsHelpers.get_asset_tools().import_asset_tasks(tasks)
    for task in tasks:
        if len(task.imported_object_paths) != 1:
            raise RuntimeError(f"SoundWave import failed for {task.filename}")
    for key, (path, looping, duration, digest) in bank.items():
        obj = lib.load_asset(f"{dest}/{key}")
        if not isinstance(obj, ue.SoundWave) or obj.get_name().lower() != key.lower():
            raise RuntimeError(f"Expected SoundWave at {dest}/{key}")
        if abs(obj.get_editor_property("duration") - duration) > 0.005 or obj.get_editor_property("num_channels") != 1:
            raise RuntimeError(f"Source length/channel mismatch for {path}")
        if lib.get_metadata_tag(obj, tag) != digest or obj.get_editor_property("looping") != looping:
            obj.set_editor_property("looping", looping)
            lib.set_metadata_tag(obj, tag, digest)
            if not lib.save_loaded_asset(obj, False):
                raise RuntimeError(f"Could not save {obj.get_path_name()}")
        if obj.get_editor_property("looping") != looping or lib.get_metadata_tag(obj, tag) != digest:
            raise RuntimeError(f"Invalid settings for {key}")
    ue.log(f"Resonance imported={len(tasks)} checked={len(bank)} loops={sum(v[1] for v in bank.values())}")


if __name__ == "__main__":
    if ue:
        base = Path(ue.Paths.convert_relative_path_to_full(ue.Paths.project_dir()))
        import_bank(inspect_bank(base))
    else:
        validated = inspect_bank(Path(__file__).resolve().parents[2])
        print(f"Resonance checked={len(validated)} loops={sum(v[1] for v in validated.values())}")
