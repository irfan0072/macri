"""Measure timestamp differences between test flashes and short audio pulses."""
import re
import statistics
import subprocess
import sys

def log(args):
    return subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-copyts", "-i", sys.argv[1],
                           *args, "-f", "null", "-"], check=True, capture_output=True, text=True).stderr

video = log(["-an", "-vf", "crop=32:32:100:50,blackdetect=d=0.2:pix_th=0.4"])
sound = log(["-vn", "-af", "silencedetect=n=-50dB:d=0.3"])
flashes = [float(t) for t in re.findall(r"black_end:([0-9.]+)", video) if float(t)<299.5]
pulses = [float(t) for t in re.findall(r"silence_end: ([0-9.]+)", sound) if float(t)<299.5]
print("Flash PTS", flashes, "Audio PTS", pulses)
if len(flashes) != 11 or len(pulses) != 11:
    raise SystemExit("Incomplete signal sequence")
delta = [(a-v)*1000 for a,v in zip(pulses,flashes)]
print("Audio minus video (ms)", [round(t,2) for t in delta])
print("Median %.2f ms, start-to-end change %+.2f ms, largest absolute difference %.2f ms" %
      (statistics.median(delta), delta[-1]-delta[0], max(map(abs,delta))))
if max(map(abs,delta)) > 120 or abs(delta[-1]-delta[0]) > 80:
    raise SystemExit("Check A/V timing")
