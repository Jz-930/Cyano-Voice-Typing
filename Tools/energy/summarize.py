#!/usr/bin/env python3
"""将测量宿主的数值记录换算成逐轮对照表。"""

import argparse
from bisect import bisect_left, bisect_right
import csv
import json
import sys
from pathlib import Path


def changes_in_window(events, start, end):
    marks = [start] + [event["at"] for event in events if start < event["at"] < end] + [end]
    gaps = [right - left for left, right in zip(marks, marks[1:])]
    return len(marks) - 2, max(gaps)


def delta(start, end, key):
    if key not in start or key not in end or end[key] < start[key]:
        return None
    return (end[key] - start[key]) / 1e9


def energy_window(start, end, ticks_to_seconds):
    # E-01 的旧字段名以 _ns 结尾，原始值同样是 Mach ticks。
    keys = ("systemCPU_ticks", "userCPU_ticks") if "systemCPU_ticks" in start else ("systemCPU_ns", "userCPU_ns")
    cpu = sum(end[key] - start[key] for key in keys) * ticks_to_seconds
    return cpu, delta(start, end, "gpuTime_ns"), delta(start, end, "energy_nj")


def since(events, origin):
    return next((event["at"] - origin for event in events if event["at"] >= origin and event["characters"]), None)


def first_resumed_change(events, preview, source_start, silence_end):
    # 从音源实际启动算。静音结束后的第一块 100 ms 帧含复声样本。
    last_silent_frame_samples = round(silence_end * 16_000)
    origin = source_start + silence_end + 0.1
    successful = sorted((item for item in preview if item["outcome"] == "returned"),
                        key=lambda item: item["completedAt"])
    completion = [item["completedAt"] for item in successful]
    for event in events:
        index = bisect_right(completion, event["at"]) - 1
        if (event["at"] >= origin and event["characters"] and index >= 0
                and successful[index]["samples"] > last_silent_frame_samples):
            return event["at"] - origin
    return None


def phase_requests(preview, start, end):
    return sum(start <= request["at"] < end for request in preview)


class SystemPower:
    def __init__(self, path):
        with path.open(newline="") as source:
            self.points = [point for point in csv.DictReader(source)
                           if point["uptime_ns"] and point["system_load_raw"]]
        self.timestamps = [int(point["uptime_ns"]) / 1e9 for point in self.points]
        if self.timestamps != sorted(set(self.timestamps)):
            raise ValueError("电池遥测的单调时钟必须严格递增")

    def summarize(self, start, end):
        left = bisect_right(self.timestamps, start) - 1
        right = bisect_left(self.timestamps, end)
        if left < 0 or right >= len(self.points) or end <= start:
            return {}
        points = self.points[left:right + 1]
        times = self.timestamps[left:right + 1]
        if any(second - first > 8.5 for first, second in zip(times, times[1:])):
            return {}
        supply_states = {point["external_power"] for point in points}
        if supply_states == {"0"}:
            supply = "battery"
        elif supply_states == {"1"}:
            supply = "ac"
        else:
            supply = "switched"
        mains = {(point["external_power"], point["charging"]) for point in points}
        if len(mains) != 1 or any(int(point["system_load_raw"]) <= 0 for point in points):
            return {"power_source_observed": supply}
        external, charging = mains.pop()
        if (external, charging) not in {("0", "0"), ("1", "0"), ("1", "1")}:
            return {}
        watts = [int(point["system_load_raw"]) / 1000 for point in points]

        def integrate(values):
            def interpolate(at, index):
                t0, t1 = times[index], times[index + 1]
                w0, w1 = values[index], values[index + 1]
                return w0 + (w1 - w0) * (at - t0) / (t1 - t0)

            inner = [(at, power) for at, power in zip(times, values) if start < at < end]
            window = [(start, interpolate(start, 0)), *inner, (end, interpolate(end, len(times) - 2))]
            return sum((power0 + power1) / 2 * (time1 - time0)
                       for (time0, power0), (time1, power1) in zip(window, window[1:]))

        integrated = integrate(watts)
        inside = [power for at, power in zip(times, watts) if start < at < end]
        summary = {
            "power_source_observed": supply,
            "system_source": "ac" if external == "1" else "battery",
            "system_charging": charging == "1",
            "system_mean_w": integrated / (end - start),
            "system_wh": integrated / 3600,
            "system_telemetry_points": len(inside),
            "system_telemetry_distinct_loads": len(set(inside)),
        }
        vi_watts = [point["voltage_current_discharge_w"] for point in points]
        if external == "0" and all(value and float(value) > 0 for value in vi_watts):
            vi_joules = integrate([float(value) for value in vi_watts])
            summary["battery_vi_w"] = vi_joules / (end - start)
            summary["battery_vi_wh"] = vi_joules / 3600
        return summary


def rows(path, external_power=None):
    result = json.loads(path.read_text())
    timebase = result["cpuTimebase"]
    ticks_to_seconds = timebase["numer"] / timebase["denom"] / 1e9
    for session in result["sessions"]:
        checkpoints = {item["name"]: item for item in session["checkpoints"]}
        usage = {name: point["usage"] for name, point in checkpoints.items()}
        stamp = {name: point["at"] for name, point in usage.items()}
        preview = [request for request in session["requests"] if request["purpose"] == "preview"]
        final, = [request for request in session["requests"] if request["purpose"] == "final"]
        receipt, = session["receipts"]
        text = session["controllerChanges"]
        panel = session["panelChanges"]
        talk_text_count, talk_text_gap = changes_in_window(text, stamp["talkStart"], stamp["talkEnd"])
        talk_panel_count, talk_panel_gap = changes_in_window(panel, stamp["talkStart"], stamp["talkEnd"])
        _, _, idle_j = energy_window(result["idleStart"], result["idleEnd"], ticks_to_seconds)
        record_cpu, record_gpu, record_j = energy_window(usage["start"], usage["stop"], ticks_to_seconds)
        _, _, total_j = energy_window(usage["start"], usage["delivered"], ticks_to_seconds)
        _, talk_gpu, talk_j = energy_window(usage["talkStart"], usage["talkEnd"], ticks_to_seconds)
        _, quiet_gpu, quiet_j = energy_window(usage["silenceSteady"], usage["silenceEnd"], ticks_to_seconds)
        quiet_end = result["plannedSilenceEnd"]
        source_start = session["sourceStartedAt"]
        first_resume = next((request["at"] for request in preview
                             if request["samples"] > round(quiet_end * 16_000)), None)
        ready_at = session.get("modelReadyAt")
        system = external_power.summarize(stamp["start"], stamp["delivered"]) if external_power else {}
        yield {
            "run": path.stem.split("-")[0],
            "tier": result["tier"],
            "mode": result["mode"],
            "fixture": result.get("fixture", "standard"),
            "display_state": result.get("displayState", "awake"),
            "temperature": session["temperature"],
            "interval_s": result["interval"],
            "continuous_interval_s": result.get("continuousInterval"),
            "preview_started": len(preview),
            "preview_returned": sum(request["outcome"] == "returned" for request in preview),
            "preview_talk": phase_requests(preview, stamp["talkStart"], stamp["talkEnd"]),
            "preview_silence": phase_requests(preview, stamp["silenceStart"], stamp["silenceEnd"]),
            "preview_steady_silence": phase_requests(preview, stamp["silenceSteady"], stamp["silenceEnd"]),
            "controller_changes_talk": talk_text_count,
            "controller_gap_s": talk_text_gap if preview else None,
            "hud_target_changes_talk": talk_panel_count,
            "hud_target_gap_s": talk_panel_gap if preview else None,
            "first_text_s": since(text, stamp["start"]),
            "first_hud_target_text_s": since(panel, stamp["start"]),
            "resume_observed_change_s": since(text, stamp["silenceEnd"]),
            "resume_request_after_frame_s": first_resume - (source_start + quiet_end + 0.1)
            if first_resume is not None else None,
            "resume_text_after_frame_s": first_resumed_change(text, preview, source_start, quiet_end),
            "load_s": ready_at - stamp["start"] if ready_at else None,
            "delivery_s": receipt["at"] - stamp["stop"],
            "final_audio_s": final["samples"] / 16_000,
            "characters_delivered": receipt["characters"],
            "idle_j": idle_j,
            "record_cpu_s": record_cpu,
            "record_gpu_s": record_gpu,
            "record_j": record_j,
            "session_j": total_j,
            "talk_j": talk_j,
            "talk_gpu_s": talk_gpu,
            "steady_silence_j": quiet_j,
            "steady_silence_gpu_s": quiet_gpu,
            "ready_footprint_mib": usage["early"]["physicalFootprint_bytes"] / 2**20,
            "peak_mib": usage["delivered"]["lifetimePeakFootprint_bytes"] / 2**20,
            "source_start_delay_s": session["sourceStartedAt"] - stamp["start"],
            "min_capture_at_stop_s": checkpoints["stop"]["audioSeconds"],
            "thermal_max": max(item["thermalState"] for item in usage.values()),
            "low_power": any(item["lowPowerMode"] for item in usage.values()),
            "power_source_observed": system.get("power_source_observed"),
            "system_source": system.get("system_source"),
            "system_charging": system.get("system_charging"),
            "system_mean_w": system.get("system_mean_w"),
            "system_wh": system.get("system_wh"),
            "battery_vi_w": system.get("battery_vi_w"),
            "battery_vi_wh": system.get("battery_vi_wh"),
            "system_telemetry_points": system.get("system_telemetry_points"),
            "system_telemetry_distinct_loads": system.get("system_telemetry_distinct_loads"),
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--system-power", type=Path)
    parser.add_argument("reports", type=Path, nargs="+")
    args = parser.parse_args()
    external_power = SystemPower(args.system_power) if args.system_power else None
    iterator = (row for path in args.reports for row in rows(path, external_power))
    first = next(iterator, None)
    if first is None:
        parser.error("没有会话记录")
    writer = csv.DictWriter(sys.stdout, fieldnames=first, delimiter="\t", lineterminator="\n")
    writer.writeheader()
    writer.writerow(first)
    writer.writerows(iterator)


if __name__ == "__main__":
    main()
