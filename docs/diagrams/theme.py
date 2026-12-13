"""Shared palette and helpers for the ReleaseGuard UC03 architecture diagrams.

Both generators (``aws_architecture.py`` and ``blue_green_rollback.py``) import
this module so the two images use one visual language: white background, the
official AWS Architecture Icons shipped with ``diagrams``, and one colour per
flow type.
"""

import base64
import pathlib
import re

from diagrams import Node

FONT = "DejaVu Sans"

# One colour per flow type. Every arrow in every diagram is one of these.
USER = "#1B7F3B"       # end-user HTTP traffic
CONTROL = "#1F4E9C"    # CI/CD deployment control
ARTIFACT = "#B35C00"   # build artifact flow
REFERENCE = "#8895A7"  # membership, provisioning, log shipping
ROLLBACK = "#B00020"   # failure and automatic rollback

INK = "#1F2933"
MUTED = "#4B5563"
BORDER = "#94A3B8"

# diagrams sizes an icon node from Node._height (1.9in). With a 1.45in-wide icon
# that leaves ~0.2in under the picture, so a two- or three-line label is drawn on
# top of the icon instead of below it. Raise it once, here, so every node in both
# diagrams has room for its label.
Node._height = 2.5

GRAPH_ATTR = {
    "bgcolor": "white",
    "fontname": FONT,
    "fontsize": "34",
    "fontcolor": INK,
    "labelloc": "t",
    "labeljust": "c",
    "pad": "0.7",
    "nodesep": "0.5",
    "ranksep": "1.05",
    "dpi": "110",
    "compound": "true",
}

NODE_ATTR = {
    "fontname": FONT,
    "fontsize": "16",
    "fontcolor": INK,
    "shape": "none",
    "width": "1.45",
    "fixedsize": "true",
    "labelloc": "b",
    "imagescale": "true",
}

EDGE_ATTR = {
    "fontname": FONT,
    "fontsize": "14",
    "fontcolor": MUTED,
    "color": REFERENCE,
}

# Light fills keep the diagram readable on a projector while still separating
# the AWS resource groups.
CLUSTER_OUTER = {
    "bgcolor": "#F5F7FA",
    "pencolor": "#5B6B7F",
    "penwidth": "2.2",
    "fontsize": "26",
    "fontcolor": INK,
    "margin": "30",
    "labeljust": "l",
}

CLUSTER_GROUP = {
    "bgcolor": "#EAF0F7",
    "pencolor": BORDER,
    "penwidth": "1.5",
    "fontsize": "21",
    "fontcolor": INK,
    "margin": "34",
    "labeljust": "l",
}

CLUSTER_SUBGROUP = {
    "bgcolor": "#FFFFFF",
    "pencolor": BORDER,
    "penwidth": "1.2",
    "fontsize": "17",
    "fontcolor": MUTED,
    "margin": "14",
    "labeljust": "l",
}

CLUSTER_PLAIN = {
    "bgcolor": "#FFFFFF",
    "pencolor": BORDER,
    "penwidth": "1.3",
    "fontsize": "19",
    "fontcolor": INK,
    "margin": "18",
    "labeljust": "l",
}


class Text(Node):
    """A node with no icon: used for legends, notes and step markers."""

    _icon = None


def inline_svg_icons(svg_path):
    """Embed the AWS icon PNGs into an SVG produced by Graphviz.

    Graphviz writes each node image as an absolute path into the ``diagrams``
    package resources, which only resolves on the machine that rendered it. The
    icons are inlined as base64 so the SVG is self-contained and renders on
    GitHub, in a browser and in a slide deck.
    """
    svg_file = pathlib.Path(svg_path)
    svg = svg_file.read_text(encoding="utf-8")
    embedded = {}

    def replace(match):
        icon = match.group(1)
        if icon not in embedded:
            data = pathlib.Path(icon).read_bytes()
            embedded[icon] = base64.b64encode(data).decode("ascii")
        return f'xlink:href="data:image/png;base64,{embedded[icon]}"'

    svg = re.sub(r'xlink:href="(/[^"]+\.png)"', replace, svg)
    svg_file.write_text(svg, encoding="utf-8")
    return len(embedded)


def text(label, **attrs):
    """Return an icon-less node with sensible defaults for captions."""
    defaults = {
        "shape": "box",
        "style": "rounded",
        "fixedsize": "false",
        "width": "3.0",
        "height": "0.9",
        "fontsize": "16",
        "fontcolor": INK,
        "labelloc": "c",
    }
    defaults.update(attrs)
    return Text(label, **defaults)
