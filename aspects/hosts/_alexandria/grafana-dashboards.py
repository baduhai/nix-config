#!/usr/bin/env python3
"""Generate the provisioned Grafana dashboards for the homelab.

The JSON files in the repo are what Grafana provisions; this script is the
authoring tool that keeps them consistent (shared palette, panel helpers).
Run from anywhere; writes to the repo dashboards dir.
"""
import json
import os
import pathlib

OUT = pathlib.Path("/var/lib/hermes/repos/nix-config/aspects/hosts/_alexandria/grafana-dashboards")
OUT.mkdir(parents=True, exist_ok=True)

DS = {"type": "prometheus", "uid": "prometheus"}

C = {
    "green": "#22c55e",
    "yellow": "#eab308",
    "orange": "#fb923c",
    "red": "#ef4444",
    "blue": "#38bdf8",
    "violet": "#a78bfa",
    "amber": "#fbbf24",
    "pink": "#f472b6",
    "teal": "#2dd4bf",
    "slate": "#64748b",
}

HOSTS = [
    ("alexandria", "Alexandria", C["blue"], "server · x86_64"),
    ("trantor", "Trantor", C["violet"], "server · aarch64"),
    ("terry", "Terry", C["amber"], "phone · aarch64"),
]

SERVICES = [
    ("forgejo", "Forgejo"),
    ("vaultwarden", "Vaultwarden"),
    ("pocket-id", "Pocket ID"),
    ("fusion", "Fusion"),
    ("nextcloud", "Nextcloud"),
    ("jellyfin", "Jellyfin"),
    ("ntfy", "ntfy"),
    ("paperless", "Paperless"),
    ("silverbullet", "SilverBullet"),
    ("wygiwyh", "WYGIWYH"),
    ("grafana", "Grafana"),
    ("hermes", "Hermes"),
]

LINKS = [
    {"asDropdown": False, "icon": "dashboard", "includeVars": False, "keepTime": True,
     "tags": [], "targetBlank": False, "title": "Command Center", "tooltip": "",
     "type": "link", "url": "/d/homelab-overview"},
    {"asDropdown": False, "icon": "bolt", "includeVars": False, "keepTime": True,
     "tags": [], "targetBlank": False, "title": "Host Deep Dive", "tooltip": "",
     "type": "link", "url": "/d/host-deep-dive"},
    {"asDropdown": False, "icon": "cloud", "includeVars": False, "keepTime": True,
     "tags": [], "targetBlank": False, "title": "Service Probes", "tooltip": "",
     "type": "link", "url": "/d/service-probes"},
]


class Dash:
    def __init__(self, uid, title, description, refresh="30s", time_from="now-6h", tags=None):
        self.uid = uid
        self.title = title
        self.refresh = refresh
        self.time_from = time_from
        self.panels = []
        self.templating = []
        self.tags = tags or ["homelab"]
        self.description = description
        self._id = 0
        self._y = 0

    def next_id(self):
        self._id += 1
        return self._id

    def row(self, title):
        self.panels.append({
            "collapsed": False,
            "gridPos": {"h": 1, "w": 24, "x": 0, "y": self._y},
            "id": self.next_id(),
            "panels": [],
            "title": title,
            "type": "row",
        })
        self._y += 1

    def add(self, panel, h, w, x):
        panel.setdefault("id", self.next_id())
        panel["gridPos"] = {"h": h, "w": w, "x": x, "y": self._y}
        self.panels.append(panel)
        if x + w >= 24:
            self._y += h
        return panel

    def add_row(self, panels, h):
        """Lay out a full-width row of (panel, w) tuples."""
        x = 0
        for panel, w in panels:
            self.add(panel, h, w, x)
            x += w

    def to_dict(self):
        return {
            "annotations": {
                "list": [{
                    "builtIn": 1,
                    "datasource": {"type": "grafana", "uid": "-- Grafana --"},
                    "enable": True,
                    "hide": True,
                    "iconColor": "rgba(0, 211, 255, 1)",
                    "name": "Annotations & Alerts",
                    "type": "dashboard",
                }]
            },
            "description": self.description,
            "editable": True,
            "fiscalYearStartMonth": 0,
            "graphTooltip": 1,
            "id": None,
            "links": LINKS,
            "panels": self.panels,
            "preload": False,
            "refresh": self.refresh,
            "schemaVersion": 39,
            "tags": self.tags,
            "templating": {"list": self.templating},
            "time": {"from": self.time_from, "to": "now"},
            "timepicker": {},
            "timezone": "browser",
            "title": self.title,
            "uid": self.uid,
            "version": 1,
            "weekStart": "",
        }

    def save(self):
        path = OUT / f"{self.uid}.json"
        with open(path, "w") as f:
            json.dump(self.to_dict(), f, indent=2)
            f.write("\n")
        return path


# ── panel builders ──────────────────────────────────────────────────────────


def thresholds(*steps):
    """steps: (color, value-or-None) pairs, base first."""
    return {"mode": "absolute", "steps": [{"color": c, "value": v} for c, v in steps]}


def target(expr, ref="A", legend=None, instant=False):
    t = {
        "datasource": DS,
        "editorMode": "code",
        "expr": expr,
        "instant": instant,
        "range": not instant,
        "refId": ref,
    }
    if legend is not None:
        t["legendFormat"] = legend
    return t


def target_list(series, instant=False):
    """series: list of (legend, expr)."""
    out = []
    for i, item in enumerate(series):
        if isinstance(item, tuple):
            legend, expr = item
        else:
            legend, expr = None, item
        out.append(target(expr, chr(ord("A") + i), legend, instant))
    return out


def fixed(name, color):
    return {
        "matcher": {"id": "byName", "options": name},
        "properties": [{"id": "color", "value": {"mode": "fixed", "fixedColor": color}}],
    }


def override(name, properties):
    return {"matcher": {"id": "byName", "options": name}, "properties": properties}


def stat(title, series, *, unit="none", decimals=None, th=None, mappings=None,
         color_mode="value", text_mode="value", graph_mode="none", orientation="auto",
         description=None, span=None, height=None, width=None, x=None, instant=True):
    p = {
        "datasource": DS,
        "description": description,
        "fieldConfig": {
            "defaults": {
                "color": {"mode": "thresholds"},
                "mappings": mappings or [],
                "thresholds": th or thresholds((C["blue"], None)),
                "unit": unit,
            },
            "overrides": [],
        },
        "options": {
            "colorMode": color_mode,
            "graphMode": graph_mode,
            "justifyMode": "auto",
            "orientation": orientation,
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "showPercentChange": False,
            "textMode": text_mode,
            "wideLayout": True,
        },
        "targets": target_list(series, instant=instant),
        "title": title,
        "type": "stat",
    }
    if decimals is not None:
        p["fieldConfig"]["defaults"]["decimals"] = decimals
    if height is not None:
        return p, (height, width, x)
    return p


def timeseries(title, series, *, unit="short", decimals=None, th=None, min_v=None, max_v=None,
               fill=22, gradient="opacity", stacking="none", line_width=2,
               interpolation="linear", legend_calcs=("last", "max"),
               legend_mode="table", options_extra=None, description=None,
               overrides=None, display_name=None):
    p = {
        "datasource": DS,
        "description": description,
        "fieldConfig": {
            "defaults": {
                "color": {"mode": "palette-classic"},
                "custom": {
                    "axisBorderShow": False,
                    "axisCenteredZero": False,
                    "axisColorMode": "text",
                    "axisLabel": "",
                    "axisPlacement": "auto",
                    "barAlignment": 0,
                    "drawStyle": "line",
                    "fillOpacity": fill,
                    "gradientMode": gradient,
                    "hideFrom": {"legend": False, "tooltip": False, "viz": False},
                    "insertNulls": False,
                    "lineInterpolation": interpolation,
                    "lineWidth": line_width,
                    "pointSize": 5,
                    "scaleDistribution": {"type": "linear"},
                    "showPoints": "never",
                    "spanNulls": True,
                    "stacking": {"group": "A", "mode": stacking},
                    "thresholdsStyle": {"mode": "off"},
                },
                "mappings": [],
                "thresholds": th or thresholds((C["green"], None)),
                "unit": unit,
            },
            "overrides": overrides or [],
        },
        "options": {
            "legend": {"calcs": list(legend_calcs), "displayMode": legend_mode, "placement": "bottom", "showLegend": True},
            "tooltip": {"mode": "multi", "sort": "desc"},
        },
        "targets": target_list(series),
        "title": title,
        "type": "timeseries",
    }
    if decimals is not None:
        p["fieldConfig"]["defaults"]["decimals"] = decimals
    if min_v is not None:
        p["fieldConfig"]["defaults"]["min"] = min_v
    if max_v is not None:
        p["fieldConfig"]["defaults"]["max"] = max_v
    if options_extra:
        p["options"].update(options_extra)
    return p


def gauge(title, expr, *, unit="percent", min_v=0, max_v=100, th=None, legend=None, description=None, decimals=1):
    return {
        "datasource": DS,
        "description": description,
        "fieldConfig": {
            "defaults": {
                "color": {"mode": "thresholds"},
                "decimals": decimals,
                "mappings": [],
                "max": max_v,
                "min": min_v,
                "thresholds": th or thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90)),
                "unit": unit,
            },
            "overrides": [],
        },
        "options": {
            "minVizHeight": 75,
            "minVizWidth": 75,
            "orientation": "auto",
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "showThresholdLabels": False,
            "showThresholdMarkers": True,
            "sizing": "auto",
        },
        "targets": [target(expr, "A", legend, instant=True)],
        "title": title,
        "type": "gauge",
    }


def bargauge(title, series, *, unit="percent", min_v=0, max_v=100, th=None, description=None,
             orientation="horizontal", decimals=1, display_mode="gradient"):
    return {
        "datasource": DS,
        "description": description,
        "fieldConfig": {
            "defaults": {
                "color": {"mode": "thresholds"},
                "decimals": decimals,
                "mappings": [],
                "max": max_v,
                "min": min_v,
                "thresholds": th or thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90)),
                "unit": unit,
            },
            "overrides": [],
        },
        "options": {
            "displayMode": display_mode,
            "maxVizHeight": 300,
            "minVizHeight": 16,
            "minVizWidth": 8,
            "namePlacement": "auto",
            "orientation": orientation,
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "showUnfilled": True,
            "sizing": "auto",
            "valueMode": "color",
        },
        "targets": target_list(series, instant=True),
        "title": title,
        "type": "bargauge",
    }


def state_timeline(title, series, *, show_value="never", row_height=0.7, legend_mode="list",
                   mappings=None, th=None, description=None, legend=True):
    return {
        "datasource": DS,
        "description": description,
        "fieldConfig": {
            "defaults": {
                "color": {"mode": "thresholds"},
                "custom": {
                    "fillOpacity": 75,
                    "hideFrom": {"legend": False, "tooltip": False, "viz": False},
                    "insertNulls": False,
                    "lineWidth": 0,
                    "spanNulls": False,
                },
                "mappings": mappings or [],
                "thresholds": th or thresholds((C["red"], None), (C["green"], 1)),
                "unit": "none",
            },
            "overrides": [],
        },
        "options": {
            "alignValue": "left",
            "legend": {"calcs": [], "displayMode": legend_mode, "placement": "bottom", "showLegend": legend},
            "mergeValues": True,
            "rowHeight": row_height,
            "showValue": show_value,
            "tooltip": {"mode": "single", "sort": "none"},
        },
        "targets": target_list(series),
        "title": title,
        "type": "state-timeline",
    }


def text_panel(content, *, transparent=True):
    return {
        "options": {
            "code": {"language": "plaintext", "showLineNumbers": False, "showMiniMap": False},
            "content": content,
            "mode": "markdown",
        },
        "transparent": transparent,
        "type": "text",
    }


def updown_map():
    return [{
        "type": "value",
        "options": {
            "0": {"color": C["red"], "index": 0, "text": "DOWN"},
            "1": {"color": C["green"], "index": 1, "text": "UP"},
        },
    }]


def status_override(name, color):
    """Give one series a fixed colour inside a panel whose names are dynamic."""
    return fixed(name, color)


# ── shared query fragments ───────────────────────────────────────────────────

def q_cpu_percent(host, mode="idle"):
    return (f'100 - (avg(rate(node_cpu_seconds_total{{host="{host}",mode="{mode}"}}'
            f'[$__rate_interval])) * 100)')


def q_mem_percent(host):
    return (f'100 * (1 - node_memory_MemAvailable_bytes{{host="{host}"}} / '
            f'node_memory_MemTotal_bytes{{host="{host}"}})')


def q_disk_percent(host, mount="/"):
    return (f'100 * (1 - node_filesystem_avail_bytes{{host="{host}",mountpoint="{mount}"}} / '
            f'node_filesystem_size_bytes{{host="{host}",mountpoint="{mount}"}})')


def q_rx(host):
    return (f'sum(rate(node_network_receive_bytes_total{{host="{host}",'
            f'device!~"lo|veth.*|ve-.*|docker.*|br-.*"}}[$__rate_interval]))')


def q_tx(host):
    return (f'sum(rate(node_network_transmit_bytes_total{{host="{host}",'
            f'device!~"lo|veth.*|ve-.*|docker.*|br-.*"}}[$__rate_interval]))')


# ── 1. Command Center ────────────────────────────────────────────────────────

def build_overview():
    d = Dash(
        "homelab-overview",
        "Homelab · Command Center",
        "Fleet-wide view of Alexandria, Trantor and Terry: host health, service availability, "
        "resource pressure and the monitoring stack itself.",
        refresh="30s",
    )

    # Hero row
    d.add(stat("HOSTS ONLINE", [("", 'count(up{job="node"} == 1)')],
               th=thresholds((C["red"], None), (C["green"], 3)), decimals=0,
               color_mode="value", text_mode="value",
               mappings=[{"type": "value", "options": {
                   str(n): {"index": n, "text": f"{n} / 3"} for n in range(4)}}],
               description="node_exporter targets answering Prometheus (alexandria, trantor, terry)."), 5, 6, 0)
    d.add(stat("SERVICES UP", [("", "sum(probe_success)")],
               th=thresholds((C["red"], None), (C["yellow"], 10), (C["green"], 12)), decimals=0,
               color_mode="value", text_mode="value",
               mappings=[{"type": "value", "options": {
                   str(n): {"index": n, "text": f"{n} / 12"} for n in range(13)}}],
               description="HTTPS probes passing from alexandria's blackbox_exporter (all services + Hermes)."), 5, 6, 6)
    d.add(stat("FAILED UNITS", [("", 'sum(node_systemd_unit_state{state="failed"})')],
               th=thresholds((C["green"], None), (C["red"], 1)), decimals=0,
               color_mode="value", text_mode="value",
               description="systemd units in the failed state across the three hosts."), 5, 6, 12)
    d.add(stat("REBOOT PENDING", [("", "sum(nixos_reboot_pending)")],
               th=thresholds((C["green"], None), (C["amber"], 1)), decimals=0,
               color_mode="value", text_mode="value",
               mappings=[{"type": "value", "options": {
                   "0": {"color": C["green"], "index": 0, "text": "CLEAR"},
                   "1": {"color": C["amber"], "index": 1, "text": "1 host"},
                   "2": {"color": C["amber"], "index": 2, "text": "2 hosts"},
                   "3": {"color": C["amber"], "index": 3, "text": "3 hosts"}}}],
               description="Hosts whose running generation differs from the booted one; a switch needs a reboot to fully land."), 5, 6, 18)

    # Host cards
    x = 0
    for key, name, color, subtitle in HOSTS:
        card = stat(
            f"{name} · {subtitle}",
            [
                ("CPU", q_cpu_percent(key)),
                ("Memory", q_mem_percent(key)),
                ("Disk", q_disk_percent(key)),
                ("Uptime", f'time() - node_boot_time_seconds{{host="{key}"}}'),
            ],
            unit="percent",
            decimals=1,
            th=thresholds((C["green"], None), (C["yellow"], 70), (C["red"], 85)),
            color_mode="value",
            text_mode="value_and_name",
            orientation="horizontal",
            description=f"Live health of {name}: CPU busy, RAM in use, root filesystem, uptime.",
        )
        card["fieldConfig"]["overrides"] = [
            override("Uptime", [
                {"id": "unit", "value": "s"},
                {"id": "decimals", "value": 0},
                {"id": "thresholds", "value": thresholds((C["green"], None))},
            ]),
            override("Memory", [
                {"id": "thresholds", "value": thresholds((C["green"], None), (C["yellow"], 80), (C["red"], 92))},
            ]),
            override("Disk", [
                {"id": "thresholds", "value": thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90))},
            ]),
        ]
        d.add(card, 5, 8, x)
        x += 8

    # Services
    d.row("SERVICES")
    tile_x = 0
    for key, name in SERVICES:
        tile = stat(
            name,
            [("", f'probe_success{{service="{key}"}}')],
            color_mode="background",
            text_mode="value",
            mappings=updown_map(),
            th=thresholds((C["red"], None), (C["green"], 1)),
        )
        d.add(tile, 3, 4, tile_x)
        tile_x = 0 if tile_x == 20 else tile_x + 4
    timeline = state_timeline(
        "Availability timeline",
        [("{{service}}", "probe_success")],
        legend=False,
        description="HTTPS probe from alexandria every 15s. Green = expected HTTP response, red = failure or timeout.",
    )
    d.add(timeline, 10, 24, 0)

    # Resources
    d.row("RESOURCES")
    cpu = timeseries(
        "CPU usage by host",
        [(name, q_cpu_percent(key)) for key, name, _, _ in HOSTS],
        unit="percent", min_v=0, max_v=100, fill=28,
        overrides=[status_override(name, color) for _, name, color, _ in HOSTS],
        description="100% minus idle time, averaged across cores, 15s scrape.",
    )
    d.add(cpu, 8, 12, 0)
    mem = timeseries(
        "Memory in use by host",
        [(name, q_mem_percent(key)) for key, name, _, _ in HOSTS],
        unit="percent", min_v=0, max_v=100, fill=22,
        overrides=[status_override(name, color) for _, name, color, _ in HOSTS],
        description="(MemTotal - MemAvailable) / MemTotal.",
    )
    d.add(mem, 8, 12, 12)
    net = timeseries(
        "Network throughput by host",
        [(name, f"({q_rx(key)}) + ({q_tx(key)})") for key, name, _, _ in HOSTS],
        unit="Bps", fill=24,
        overrides=[status_override(name, color) for _, name, color, _ in HOSTS],
        description="Received + transmitted bytes/s, loopback and container veths excluded.",
    )
    d.add(net, 8, 12, 0)
    temp = timeseries(
        "Temperatures",
        [
            ("Alexandria · max core", 'max(node_hwmon_temp_celsius{host="alexandria"})'),
            ("Terry · max zone", 'max(node_hwmon_temp_celsius{host="terry"})'),
        ],
        unit="celsius", fill=20,
        overrides=[status_override("Alexandria · max core", C["blue"]),
                   status_override("Terry · max zone", C["amber"])],
        description="Highest hwmon sensor on each host. Trantor exposes no temperature sensors.",
    )
    d.add(temp, 8, 12, 12)

    # Storage + NixOS
    d.row("STORAGE & OS STATE")
    disk = bargauge(
        "Root filesystem usage",
        [(name, q_disk_percent(key)) for key, name, _, _ in HOSTS],
        unit="percent", decimals=1,
        description="Used percentage of each host's / filesystem.",
    )
    d.add(disk, 6, 12, 0)
    gens = stat(
        "NixOS · time since last activation",
        [(name, f'time() - nixos_generation_activated_timestamp_seconds{{host="{key}"}}')
         for key, name, _, _ in HOSTS],
        unit="s", decimals=0,
        text_mode="value_and_name", orientation="horizontal",
        th=thresholds((C["blue"], None)),
        description="Age of the active NixOS generation (from the textfile collector) — "
                    "shows when the weekly switch last landed.",
    )
    d.add(gens, 6, 12, 12)

    # Monitoring stack
    d.row("MONITORING STACK")
    targets_up = stat(
        "Scrape targets healthy",
        [("", "sum(up) / count(up) * 100")],
        unit="percent", decimals=1,
        th=thresholds((C["red"], None), (C["green"], 99)),
        description="Prometheus scrape targets that answered on the last scrape.",
    )
    d.add(targets_up, 5, 8, 0)
    series = stat(
        "Active time series",
        [("", "prometheus_tsdb_head_series")],
        decimals=0,
        th=thresholds((C["blue"], None)),
        description="Series currently in Prometheus' head block.",
    )
    d.add(series, 5, 8, 8)
    storage = stat(
        "Prometheus TSDB size",
        [("", "sum(prometheus_tsdb_storage_blocks_bytes + prometheus_tsdb_wal_storage_size_bytes + prometheus_tsdb_head_chunks_storage_size_bytes)")],
        unit="bytes", decimals=1,
        th=thresholds((C["blue"], None)),
        description="On-disk size of Prometheus' persisted blocks (90 day retention).",
    )
    d.add(storage, 5, 8, 16)

    return d.save()


# ── 2. Host Deep Dive ────────────────────────────────────────────────────────

def build_host():
    d = Dash(
        "host-deep-dive",
        "Homelab · Host Deep Dive",
        "One host at a time: CPU, memory, storage, network, temperatures, NixOS state and the "
        "services it hosts.",
        refresh="30s",
    )
    d.templating.append({
        "current": {"selected": True, "text": "Alexandria", "value": "alexandria"},
        "hide": 0,
        "includeAll": False,
        "label": "Host",
        "multi": False,
        "name": "host",
        "options": [
            {"selected": True, "text": "Alexandria", "value": "alexandria"},
            {"selected": False, "text": "Trantor", "value": "trantor"},
            {"selected": False, "text": "Terry", "value": "terry"},
        ],
        "query": "Alexandria : alexandria, Trantor : trantor, Terry : terry",
        "skipUrlSync": False,
        "type": "custom",
    })

    d.add(stat("Uptime", [("", 'time() - node_boot_time_seconds{host="$host"}')],
               unit="s", decimals=0, th=thresholds((C["blue"], None)),
               description="Time since last boot."), 4, 4, 0)
    d.add(stat("Load average · 1m", [("", 'node_load1{host="$host"}')],
               decimals=2, th=thresholds((C["blue"], None)),
               description="1-minute load average. Compare against the core count."), 4, 4, 4)
    d.add(stat("CPU busy", [("", q_cpu_percent("$host"))],
               unit="percent", decimals=1,
               th=thresholds((C["green"], None), (C["yellow"], 70), (C["red"], 85))), 4, 4, 8)
    d.add(stat("Memory used", [("", q_mem_percent("$host"))],
               unit="percent", decimals=1,
               th=thresholds((C["green"], None), (C["yellow"], 80), (C["red"], 92))), 4, 4, 12)
    d.add(stat("Root disk used", [("", q_disk_percent("$host"))],
               unit="percent", decimals=1,
               th=thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90))), 4, 4, 16)
    d.add(stat("Temperature", [("", 'max(node_hwmon_temp_celsius{host="$host"})')],
               unit="celsius", decimals=1,
               th=thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90)),
               description="Hottest hwmon sensor (no data on trantor: no sensors exposed)."), 4, 4, 20)

    d.row("CPU")
    modes = timeseries(
        "CPU time by mode",
        [("{{mode}}", 'sum by (mode) (rate(node_cpu_seconds_total{host="$host",mode!="idle"}[$__rate_interval])) * 100 / '
                      'scalar(count(count by (cpu) (node_cpu_seconds_total{host="$host",mode="idle"})))')],
        unit="percent", min_v=0, max_v=100, fill=55, stacking="normal", line_width=1,
        legend_calcs=("mean", "max"),
        description="Non-idle CPU time split by mode, normalised so 100% = all cores busy "
                    "(matches the CPU busy stat above).",
    )
    d.add(modes, 8, 12, 0)
    load = timeseries(
        "Load average",
        [
            ("1m", 'node_load1{host="$host"}'),
            ("5m", 'node_load5{host="$host"}'),
            ("15m", 'node_load15{host="$host"}'),
        ],
        unit="short", fill=10,
        overrides=[status_override("1m", C["pink"]), status_override("5m", C["blue"]),
                   status_override("15m", C["slate"])],
        description="Run queue length over 1, 5 and 15 minutes.",
    )
    d.add(load, 8, 12, 12)

    d.row("MEMORY")
    mem_break = timeseries(
        "Memory breakdown",
        [
            ("used", 'node_memory_MemTotal_bytes{host="$host"} - node_memory_MemFree_bytes{host="$host"} '
                     '- node_memory_Buffers_bytes{host="$host"} - node_memory_Cached_bytes{host="$host"} '
                     '- node_memory_SReclaimable_bytes{host="$host"}'),
            ("cache", 'node_memory_Cached_bytes{host="$host"} + node_memory_SReclaimable_bytes{host="$host"}'),
            ("buffers", 'node_memory_Buffers_bytes{host="$host"}'),
            ("free", 'node_memory_MemFree_bytes{host="$host"}'),
        ],
        unit="bytes", fill=60, stacking="normal", line_width=1, min_v=0,
        overrides=[status_override("used", C["pink"]), status_override("cache", C["violet"]),
                   status_override("buffers", C["teal"]), status_override("free", "#334155")],
        description="Stacked to total RAM: application memory, page cache, buffers, free.",
    )
    d.add(mem_break, 8, 12, 0)
    d.add(gauge("Memory used", q_mem_percent("$host"),
                th=thresholds((C["green"], None), (C["yellow"], 80), (C["red"], 92))), 8, 6, 12)
    d.add(gauge("Root disk used", q_disk_percent("$host"),
                th=thresholds((C["green"], None), (C["yellow"], 75), (C["red"], 90))), 8, 6, 18)

    d.row("STORAGE & I/O")
    fs = bargauge(
        "Filesystem usage",
        [("{{mountpoint}}", 'max by (mountpoint) (100 * (1 - '
                            'node_filesystem_avail_bytes{host="$host",mountpoint!="/nix/store",fstype=~"ext4|xfs|btrfs|vfat|ntfs|zfs"} / '
                            'node_filesystem_size_bytes{host="$host",mountpoint!="/nix/store",fstype=~"ext4|xfs|btrfs|vfat|ntfs|zfs"}))')],
        unit="percent", decimals=1,
        description="Real block filesystems only (no tmpfs, overlay or pseudo filesystems).",
    )
    d.add(fs, 7, 12, 0)
    io = timeseries(
        "Disk I/O",
        [
            ("{{device}} · read", 'rate(node_disk_read_bytes_total{host="$host",device!~"loop.*|ram.*|zram.*"}[$__rate_interval])'),
            ("{{device}} · write", 'rate(node_disk_write_bytes_total{host="$host",device!~"loop.*|ram.*|zram.*"}[$__rate_interval])'),
        ],
        unit="Bps", fill=30, legend_calcs=("last", "max"),
        description="Block device read and write throughput.",
    )
    d.add(io, 7, 12, 12)

    d.row("NETWORK & SYSTEM")
    nw = timeseries(
        "Network throughput",
        [
            ("received", 'sum(rate(node_network_receive_bytes_total{host="$host",device!~"lo|veth.*|ve-.*|docker.*|br-.*"}[$__rate_interval]))'),
            ("sent", 'sum(rate(node_network_transmit_bytes_total{host="$host",device!~"lo|veth.*|ve-.*|docker.*|br-.*"}[$__rate_interval]))'),
        ],
        unit="Bps", fill=30,
        overrides=[status_override("received", C["teal"]), status_override("sent", C["orange"])],
        description="All non-loopback interfaces summed (physical, Wi-Fi, tailscale0).",
    )
    d.add(nw, 7, 12, 0)

    nix_state = stat(
        "NixOS state",
        [
            ("Generation", 'nixos_generation_current{host="$host"}'),
            ("Reboot pending", 'nixos_reboot_pending{host="$host"}'),
            ("Profile drift", 'nixos_activation_drift{host="$host"}'),
            ("Failed units", 'sum(node_systemd_unit_state{host="$host",state="failed"})'),
        ],
        decimals=0, text_mode="value_and_name", orientation="horizontal",
        th=thresholds((C["blue"], None)),
        mappings=[{
            "type": "value",
            "options": {
                "0": {"color": C["green"], "index": 0, "text": "no"},
                "1": {"color": C["red"], "index": 1, "text": "YES"},
            },
        }],
        description="Active generation, whether a reboot is pending, whether the running system "
                    "drifted from the profile, and failed systemd units.",
    )
    nix_state["fieldConfig"]["overrides"] = [
        override("Reboot pending", [{"id": "thresholds", "value": thresholds((C["green"], None), (C["red"], 1))}]),
        override("Profile drift", [{"id": "thresholds", "value": thresholds((C["green"], None), (C["red"], 1))}]),
        override("Failed units", [{"id": "thresholds", "value": thresholds((C["green"], None), (C["red"], 1))}]),
    ]
    d.add(nix_state, 7, 12, 12)

    d.row("SERVICES ON THIS HOST")
    st = state_timeline(
        "Service availability",
        [("{{service}}", 'probe_success{host="$host"}')],
        legend=False,
        description="HTTPS probes for services hosted on the selected host.",
    )
    d.add(st, 6, 24, 0)

    return d.save()


# ── 3. Service Probes ────────────────────────────────────────────────────────

def build_services():
    d = Dash(
        "service-probes",
        "Homelab · Service Probes",
        "Blackbox HTTP probes from alexandria for every service: availability, response time "
        "breakdown, status codes and TLS certificate expiry.",
        refresh="1m",
    )
    d.templating.append({
        "current": {"selected": True, "text": "Forgejo", "value": "forgejo"},
        "hide": 0,
        "includeAll": False,
        "label": "Service",
        "multi": False,
        "name": "service",
        "options": [
            {"selected": (n == "Forgejo"), "text": n, "value": v} for v, n in SERVICES
        ],
        "query": ", ".join(f"{n} : {v}" for v, n in SERVICES),
        "skipUrlSync": False,
        "type": "custom",
    })

    d.add(stat("Status", [("", 'probe_success{service="$service"}')],
               mappings=updown_map(), th=thresholds((C["red"], None), (C["green"], 1)),
               color_mode="background", text_mode="value",
               description="Latest probe result."), 4, 4, 0)
    d.add(stat("Availability · 24h", [("", 'avg_over_time(probe_success{service="$service"}[24h]) * 100')],
               unit="percent", decimals=2,
               th=thresholds((C["red"], None), (C["yellow"], 95), (C["green"], 99.9)),
               description="Fraction of successful probes over the last 24 hours."), 4, 4, 4)
    d.add(stat("Response time · 5m avg",
               [("", 'avg_over_time(probe_duration_seconds{service="$service"}[5m])')],
               unit="s", decimals=3,
               th=thresholds((C["green"], None), (C["yellow"], 1), (C["red"], 3)),
               description="Average probe duration over the last 5 minutes."), 4, 4, 8)
    d.add(stat("DNS lookup · 5m avg",
               [("", 'avg_over_time(probe_dns_lookup_time_seconds{service="$service"}[5m])')],
               unit="s", decimals=3, th=thresholds((C["blue"], None)),
               description="Time spent resolving the service name in the last 5 minutes."), 4, 4, 12)
    d.add(stat("HTTP status", [("", 'probe_http_status_code{service="$service"}')],
               decimals=0, th=thresholds((C["green"], None), (C["red"], 400)),
               description="Status code returned by the last probe."), 4, 4, 16)
    d.add(stat("Certificate expires in",
               [("", '(probe_ssl_earliest_cert_expiry{service="$service"} - time()) / 86400')],
               unit="d", decimals=0,
               th=thresholds((C["red"], None), (C["yellow"], 14), (C["green"], 30)),
               description="Days until the earliest TLS certificate in the chain expires (ACME/DNS-01)."), 4, 4, 20)

    d.row("LATENCY")
    lat = timeseries(
        "Probe latency",
        [("total", 'probe_duration_seconds{service="$service"}')],
        unit="s", fill=25, legend_calcs=("last", "mean", "max"),
        overrides=[status_override("total", C["blue"])],
        description="End-to-end blackbox HTTP probe duration.",
    )
    d.add(lat, 8, 12, 0)
    phases = timeseries(
        "Latency breakdown by phase",
        [("{{phase}}", 'probe_http_duration_seconds{service="$service"}')],
        unit="s", fill=55, stacking="normal", line_width=1, legend_calcs=("mean", "max"),
        description="resolve → connect → tls → processing → transfer, stacked.",
    )
    d.add(phases, 8, 12, 12)

    d.row("AVAILABILITY & TLS")
    st = state_timeline(
        "Status history",
        [("{{service}}", 'probe_success{service="$service"}')],
        description="Green = expected HTTP response, red = failed or timed-out probe.",
    )
    d.add(st, 7, 12, 0)
    cert = timeseries(
        "Certificate expiry · days left",
        [("days left", '(probe_ssl_earliest_cert_expiry{service="$service"} - time()) / 86400')],
        unit="none", decimals=0, min_v=0, fill=20,
        th=thresholds((C["red"], None), (C["yellow"], 14), (C["green"], 30)),
        overrides=[status_override("days left", C["green"])],
        description="Days until the TLS certificate expires; ACME renews around 30 days left.",
    )
    d.add(cert, 7, 12, 12)

    d.row("ALL SERVICES")
    all_lat = timeseries(
        "Latency by service",
        [("{{service}}", "probe_duration_seconds")],
        unit="s", fill=12, legend_mode="table",
        description="Every service's probe latency on one chart.",
    )
    d.add(all_lat, 8, 12, 0)
    avail = bargauge(
        "Availability · 24h by service",
        [("{{service}}", 'avg by (service) (avg_over_time(probe_success{job="blackbox"}[24h])) * 100')],
        unit="percent", decimals=2,
        th=thresholds((C["red"], None), (C["yellow"], 95), (C["green"], 99.9)),
        description="24-hour probe success rate for every service.",
    )
    d.add(avail, 8, 12, 12)

    return d.save()


if __name__ == "__main__":
    for fn in (build_overview, build_host, build_services):
        p = fn()
        print("wrote", p, p.stat().st_size, "bytes")
