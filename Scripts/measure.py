#!/usr/bin/env python3
"""Read-only sampling of an existing CiFi process; never starts an app."""
import sys, subprocess, json, time, re, os
from pathlib import Path

app=Path(sys.argv[1] if len(sys.argv)>1 else "/Applications/CiFi.app").resolve()
duration=max(10,int(sys.argv[2]) if len(sys.argv)>2 else 90)
assert app.name=="CiFi.app" and (app/"Contents/MacOS/CiFi").is_file()
def output(*args):
    return subprocess.check_output(args,text=True,stderr=subprocess.DEVNULL).strip()

pids=output("pgrep","-f","^"+re.escape(str(app/"Contents/MacOS/CiFi"))+"( |$)").splitlines()
if len(pids)!=1: raise SystemExit("Exactly one matching CiFi process required")
pid=pids[0]
def sample():
    t,r=output("ps","-p",pid,"-o","time=,rss=").split()
    seconds=0.0
    for v in t.split(":"): seconds=seconds*60+float(v)
    return seconds,int(r)/1024
start=time.monotonic()
cpu0,rss0=sample()
data=[rss0]
while time.monotonic()-start<duration:
    time.sleep(min(5,max(0,duration-(time.monotonic()-start))))
    cpu,rss=sample()
    data.append(rss)
elapsed=time.monotonic()-start
result={"seconds":round(elapsed,2),"cpu_percent_one_core":round((cpu-cpu0)*100/elapsed,3),
        "rss_mib_average":round(sum(data)/len(data),2),"rss_mib_peak":round(max(data),2),
        "package_bytes":sum(p.stat().st_size for p in app.rglob('*') if p.is_file())}
try:
    info=output("/usr/bin/footprint","-p",pid,"-s")
    result["physical_footprint"]=re.search(r"Footprint:\s*([0-9.]+\s*[KMGT]?B)",info).group(1)
except (subprocess.SubprocessError, OSError, AttributeError): pass
print(json.dumps(result,indent=2))
