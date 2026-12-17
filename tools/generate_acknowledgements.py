#!/usr/bin/env python3
"""Write the app's open-source acknowledgements (licence texts of the code linked into the app).

Usage:
    python3 -I tools/generate_acknowledgements.py <SourcePackages/checkouts directory>

The checkouts directory is Xcode's resolved Swift packages for HearingSense.xcodeproj
(DerivedData/HearingSense-*/SourcePackages/checkouts). The MLX sources come from
packages/RuntimeDependencies (tools/prepare_qwen_runtime.py). Output:
apps/ios/HearingSense/Resources/Acknowledgements.txt, shown by AcknowledgementsView: a line
"## Name" starts a component, paragraphs are separated by blank lines.

Build-time only packages (swift-syntax, used by macros) are not linked into the app and are left
out. Run again whenever a dependency changes.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "packages" / "RuntimeDependencies"
OUTPUT = ROOT / "apps" / "ios" / "HearingSense" / "Resources" / "Acknowledgements.txt"

# (display name, files relative to their root, root key)
COMPONENTS = [
    ("MLX Swift", ["LICENSE"], ("runtime", "mlx-swift")),
    ("MLX Swift LM", ["LICENSE"], ("runtime", "mlx-swift-lm")),
    ("MLX", ["LICENSE"], ("runtime", "mlx-swift/Source/Cmlx/mlx")),
    ("MLX C", ["LICENSE"], ("runtime", "mlx-swift/Source/Cmlx/mlx-c")),
    ("metal-cpp", ["LICENSE.txt"], ("runtime", "mlx-swift/Source/Cmlx/metal-cpp")),
    ("{fmt}", ["LICENSE"], ("runtime", "mlx-swift/Source/Cmlx/fmt")),
    ("JSON for Modern C++", ["LICENSE.MIT"], ("runtime", "mlx-swift/Source/Cmlx/json")),
    ("Swift Transformers", ["LICENSE"], ("checkouts", "swift-transformers")),
    ("Swift Hugging Face", ["LICENSE"], ("checkouts", "swift-huggingface")),
    ("Swift Jinja", ["LICENSE"], ("checkouts", "swift-jinja")),
    ("Swift Collections", ["LICENSE.txt"], ("checkouts", "swift-collections")),
    ("Swift Numerics", ["LICENSE.txt"], ("checkouts", "swift-numerics")),
    ("Swift Crypto", ["LICENSE.txt", "NOTICE.txt"], ("checkouts", "swift-crypto")),
    ("Swift ASN.1", ["LICENSE.txt", "NOTICE.txt"], ("checkouts", "swift-asn1")),
    ("EventSource", ["LICENSE.md"], ("checkouts", "EventSource")),
    ("yyjson", ["LICENSE"], ("checkouts", "yyjson")),
    ("FluidAudio", ["LICENSE"], ("checkouts", "FluidAudio")),
    # Clustering code FluidAudio's offline diarizer is built with.
    ("fastcluster (in FluidAudio)", ["fastcluster-LICENSE.md"], ("checkouts", "FluidAudio/ThirdPartyLicenses")),
    ("VBx (in FluidAudio)", ["vbx-LICENSE.md"], ("checkouts", "FluidAudio/ThirdPartyLicenses")),
]

HEADER = """Hearing Sense uses the following open-source software. Their licences are reproduced below.

The optional summary model, Qwen3.5-4B (Qwen team, Alibaba Cloud), is not part of the app; it is
downloaded on request under the Apache License 2.0.

The models that tell voices apart in a summarized recording are part of the app: the Core ML
conversion by Fluid Inference (FluidInference/speaker-diarization-coreml) of pyannote's
speaker-diarization-community-1 pipeline (pyannote segmentation, WeSpeaker speaker embedding,
PLDA scoring from Brno University of Technology's VBx), licensed under the Creative Commons
Attribution 4.0 International licence (https://creativecommons.org/licenses/by/4.0/). The models
are used unchanged.

Where the app also carries the Sortformer speaker model: Streaming Sortformer 4spk v2.1 by NVIDIA
(nvidia/diar_streaming_sortformer_4spk-v2.1), in the Core ML conversion by Fluid Inference
(FluidInference/diar-streaming-sortformer-coreml, "NVIDIA High v2.1", palettized). Licensed by
NVIDIA Corporation under the NVIDIA Open Model License; the agreement is reproduced at the end of
this text.
"""

# Licence texts kept in the repository (models, not code packages): (title, file under tools/licenses).
MODEL_LICENSES = [
    ("NVIDIA Open Model License Agreement (Sortformer speaker model)", "NVIDIA-Open-Model-License.txt"),
]


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    roots = {"runtime": RUNTIME, "checkouts": pathlib.Path(sys.argv[1]).expanduser()}
    parts = [HEADER]
    for name, files, (key, rel) in COMPONENTS:
        base = roots[key] / rel
        for index, file in enumerate(files):
            path = base / file
            if not path.is_file():
                print(f"missing: {path}", file=sys.stderr)
                return 1
            title = name if index == 0 else f"{name} ({file.split('.')[0]})"
            text = path.read_text(encoding="utf-8").strip()
            parts.append(f"## {title}\n\n{text}\n")
    for title, file in MODEL_LICENSES:
        text = (ROOT / "tools" / "licenses" / file).read_text(encoding="utf-8").strip()
        parts.append(f"## {title}\n\n{text}\n")
    OUTPUT.write_text("\n".join(parts), encoding="utf-8")
    print(f"wrote {OUTPUT.relative_to(ROOT)} ({OUTPUT.stat().st_size} bytes, {len(COMPONENTS)} components)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
