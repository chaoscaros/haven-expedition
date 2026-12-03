"""Encode native review PNGs with their measured timestamps, never interpolate.

Usage: python tools/encode_motion_review.py evidence/private-render-<label>
Original PNGs are retained. This video is visual evidence, not a FPS benchmark.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess


def validate_frame_paths(directory, frames, raw=False):
    """Validate the complete manifest before any extraction can write files."""
    frames_directory = (directory / "frames").resolve()
    if directory not in frames_directory.parents:
        raise ValueError("Frames directory resolves outside the capture directory")
    paths = []
    for i, frame in enumerate(frames):
        if frame.get("index") != i:
            raise ValueError("Frame indices must match capture order exactly")
        relative = Path(frame["file"])
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError("Frame paths must be relative and stay inside capture")
        if raw and relative.as_posix() != "frames/frame-%05d.png" % i:
            raise ValueError("Raw frame filenames must match extraction order exactly")
        path = (directory / relative).resolve()
        if directory not in path.parents or path.suffix.lower() != ".png":
            raise ValueError("Only PNG files within the capture directory are accepted")
        if path in paths:
            raise ValueError("Duplicate frame paths are not accepted")
        paths.append(path)
    return paths


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    directory = args.directory.resolve(strict=True)
    report_path = directory / "motion-render-review.json"
    report = json.loads(report_path.read_text(encoding="utf-8-sig"))
    if not report.get("completed") or report.get("failures"):
        raise ValueError("Capture did not pass; preserve the failed evidence without labeling it accepted.")
    frames = report["frames"]
    if len(frames) < 2 or len(frames) != report["frame_count"]:
        raise ValueError("Incomplete capture frame manifest")
    times = [float(f["timestamp_seconds"]) for f in frames]
    if any(not math.isfinite(t) for t in times) or any(b <= a for a, b in zip(times, times[1:])):
        raise ValueError("Timestamps must be finite and strictly increasing")
    paths = validate_frame_paths(directory, frames, bool(report.get("raw_capture")))
    output = directory / "motion-native-vfr.mp4"
    if output.exists():
        raise FileExistsError("Preserve earlier evidence; use a new capture directory")
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        raise RuntimeError("ffmpeg and ffprobe must already be installed")
    raw_receipt = None
    if report.get("raw_capture"):
        raw_info = report["raw_capture"]
        raw_file = directory / "frames.rgba"
        width, height = report["resolution"]
        if raw_info["pixel_format"] != "rgba" or raw_info["bytes_per_frame"] != width * height * 4:
            raise ValueError("Unexpected raw pixel format")
        expected = width * height * 4 * len(frames)
        if raw_file.stat().st_size != expected or raw_info["expected_bytes"] != expected:
            raise ValueError("Raw capture is truncated or has extra frames")
        if any(p.exists() for p in paths) and not all(p.exists() for p in paths):
            raise FileExistsError("Partial PNG extraction exists; preserve it and inspect before retry")
        if not all(p.exists() for p in paths):
            (directory / "frames").mkdir(exist_ok=True)
            subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "warning", "-nostdin", "-n",
                            "-f", "rawvideo", "-pixel_format", "rgba", "-video_size", "%dx%d" % (width,height),
                            "-i", raw_file.name, "-frames:v", str(len(frames)), "-fps_mode", "passthrough",
                            "-start_number", "0", "-threads", "2", "frames/frame-%05d.png"],
                           cwd=directory, check=True)
        # Verify decoded PNG pixels against the actual captured raw stream.
        raw_hash = hashlib.sha256()
        with raw_file.open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                raw_hash.update(block)
        decoded = subprocess.run([ffmpeg,"-hide_banner","-loglevel","error","-nostdin",
                                  "-start_number","0","-i","frames/frame-%05d.png",
                                  "-frames:v",str(len(frames)),"-pix_fmt","rgba",
                                  "-f","hash","-hash","sha256","-"],
                                 cwd=directory, check=True, capture_output=True, text=True)
        decoded_hash = decoded.stdout.strip().split("=")[-1].lower()
        if decoded_hash != raw_hash.hexdigest():
            raise ValueError("PNG pixels differ from native raw capture")
        raw_receipt = {"file":raw_file.name,"bytes":expected,"sha256":decoded_hash,
                       "png_pixel_stream_matches_raw":True,"raw_retained":True}
    lines = ["ffconcat version 1.0"]
    for i, frame in enumerate(frames):
        relative = Path(frame["file"])
        path = (directory / relative).resolve(strict=True)
        if directory not in path.parents or path.suffix.lower() != ".png":
            raise ValueError("Only PNG files within the capture directory are accepted")
        # Relative paths avoid Windows drive syntax in the concat demuxer.
        escaped = relative.as_posix().replace("'", "'\\''")
        lines.extend(["file '" + escaped + "'", "option framerate 1000"])
        if i + 1 < len(frames):
            lines.append("duration %.6f" % (times[i + 1] - times[i]))
    concat = directory / "motion-native.ffconcat"
    concat.write_text("\n".join(lines) + "\n", encoding="utf-8")
    command = [ffmpeg, "-hide_banner", "-loglevel", "warning", "-nostdin", "-n",
               "-f", "concat", "-safe", "0", "-i", concat.name,
               "-an", "-c:v", "libx264", "-preset", "fast", "-crf", "18",
               "-threads", "2", "-pix_fmt", "yuv420p", "-fps_mode", "vfr",
               "-enc_time_base", "1:1000", "-video_track_timescale", "1000",
               "-movflags", "+faststart", output.name]
    subprocess.run(command, cwd=directory, check=True)
    probe = subprocess.run([ffprobe, "-v", "error", "-select_streams", "v:0",
                            "-show_frames", "-show_entries", "frame=best_effort_timestamp_time",
                            "-of", "json", str(output)], check=True, capture_output=True, text=True)
    encoded = json.loads(probe.stdout)["frames"]
    pts = [float(f["best_effort_timestamp_time"]) for f in encoded]
    if len(pts) != len(times):
        raise ValueError("Encoder dropped or added frames")
    error = max(abs((p - pts[0]) - (t - times[0])) for p, t in zip(pts, times))
    if error > .002:
        raise ValueError("Encoded presentation timestamps drifted by more than 2ms")
    receipt = {
        "completed": True, "capture_report": report_path.name, "file": output.name,
        "native_frames": len(frames), "encoded_frames": len(pts),
        "first_to_last_timestamp_seconds": times[-1] - times[0],
        "max_pts_error_seconds": error, "timebase_seconds": .001,
        "source_frame_interpolation": False, "original_pngs_retained": True,
        "raw_capture": raw_receipt,
        "encoding": "H.264 CRF18; compressed viewing copy, original PNG pixels remain unchanged",
        "last_frame_duration": "encoder default 1ms; no invented capture interval or duplicated final frame",
        "sha256": hashlib.sha256(output.read_bytes()).hexdigest(),
        "scope": "Native motion visual review only; native readback and capture overhead prevent performance claims",
    }
    (directory / "motion-video-check.json").write_text(
        json.dumps(receipt, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(receipt, ensure_ascii=False))


if __name__ == "__main__":
    main()
