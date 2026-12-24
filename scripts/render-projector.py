"""Draws the picture of the projector at the top of the README, in Blender (Cycles).

    blender -b -P scripts/render-projector.py -- --out DIR [--shots projector,front] [--preview]

There is no CAD file for this projector. The shape is built here from plain solids, by eye, after the
product picture shops use for the HY300, so it shows what the thing looks like and is not a model to
measure from. The back is not drawn in detail, and no shot shows it. Needs Blender 4.2 or later.

Units: the scene is in metres; the numbers below are millimetres times MM. x is to the right, z is up
and the projector looks along -y until it is turned.
"""
import argparse
import json
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector

MM = 0.001
# the body: a tube, 90 mm across and 170 mm long, that tips on two arms
R, FRONT, REAR, WALL = 45.0, -130.0, 40.0, 2.5
PIVOT_Z = 68.0                      # height of the pivots above the table
LENS_UP = 5.5                       # the lens sits this far above the middle of the front plate
OPENING, BEZEL = 22.0, 25.5         # the lens opening and the plain ring around it (radii)

STICK = ((0.0045, 0.0048, 0.0058), (0.85, 0.86, 0.87))      # the USB stick: its colour, its lettering

SHOTS = {
    # turn: which way the projector looks (degrees, 0 = at the camera, minus = to the left); tip: nose up
    "projector": dict(size=(2400, 1260), turn=-40, tip=17, azimuth=0, elevation=17, lens=90, margin=1.22, stick=True),
    "front":     dict(size=(1800, 1800), turn=-24, tip=10, azimuth=0, elevation=8, lens=100, margin=1.12, stick=False),
}


# ------------------------------------------------------------------------------------------ materials
def material(name, color, rough=0.5, metal=0.0, spec=0.4, grain=0.0, coat=0.0):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    n, l = m.node_tree.nodes, m.node_tree.links
    b = n["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Specular IOR Level"].default_value = spec
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Coat Roughness"].default_value = 0.12
    if grain:                                             # the fine texture of moulded plastic
        c, t, u = n.new("ShaderNodeTexCoord"), n.new("ShaderNodeTexNoise"), n.new("ShaderNodeBump")
        t.inputs["Scale"].default_value = 2600
        t.inputs["Detail"].default_value = 2
        u.inputs["Strength"].default_value = grain
        u.inputs["Distance"].default_value = 0.00003
        l.new(c.outputs["Object"], t.inputs["Vector"])
        l.new(t.outputs["Fac"], u.inputs["Height"])
        l.new(u.outputs["Normal"], b.inputs["Normal"])
    return m


def glass(name, tint=(1, 1, 1), film=0.0, ior=1.52):
    """Lens glass. film is the thickness of the anti-reflection coating in nanometres: it colours what the
    surface reflects, as on a real lens."""
    m = material(name, tint, rough=0.0, spec=0.5)
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Transmission Weight"].default_value = 1.0
    b.inputs["IOR"].default_value = ior
    if film and "Thin Film Thickness" in b.inputs:
        b.inputs["Thin Film Thickness"].default_value = film
        b.inputs["Thin Film IOR"].default_value = 1.9
    return m


def glow(name, color, strength):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    n, l = m.node_tree.nodes, m.node_tree.links
    n.remove(n["Principled BSDF"])
    e = n.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = (*color, 1)
    e.inputs["Strength"].default_value = strength
    l.new(e.outputs["Emission"], n["Material Output"].inputs["Surface"])
    return m


def inside_glow(centre):
    """The inside of the lens with the lamp on: bright in the middle, then cyan and blue, black at the edge."""
    m = glow("inside the lens", (1, 1, 1), 1.0)
    n, l = m.node_tree.nodes, m.node_tree.links
    if n.get("ramp"):
        return m
    c, v, d, r = n.new("ShaderNodeTexCoord"), n.new("ShaderNodeVectorMath"), n.new("ShaderNodeVectorMath"), n.new("ShaderNodeValToRGB")
    r.name = "ramp"
    v.operation, d.operation = "MULTIPLY_ADD", "LENGTH"   # distance from the lens axis, 1.0 at 15.2 mm
    k = 1 / (15.2 * MM)
    v.inputs[1].default_value = (k, 0, k)
    v.inputs[2].default_value = (-centre[0] * MM * k, 0, -centre[1] * MM * k)
    l.new(c.outputs["Object"], v.inputs[0])
    l.new(v.outputs["Vector"], d.inputs[0])
    l.new(d.outputs["Value"], r.inputs["Fac"])
    stops = ((0.0, (2.6, 3.2, 3.6)), (0.22, (1.5, 2.3, 2.9)), (0.40, (0.10, 0.75, 1.05)), (0.62, (0.02, 0.16, 0.60)), (0.86, (0.004, 0.02, 0.10)), (1.0, (0, 0, 0)))
    ramp = r.color_ramp
    while len(ramp.elements) < len(stops):
        ramp.elements.new(0.5)
    for e, (at, color) in zip(ramp.elements, stops):
        e.position, e.color = at, (*color, 1)
    l.new(r.outputs["Color"], n["Emission"].inputs["Color"])
    return m


def surfaces():
    return dict(
        shell=material("shell", (0.80, 0.80, 0.79), rough=0.46, spec=0.35, grain=0.10),
        plate=material("plate", (0.018, 0.0185, 0.020), rough=0.50, spec=0.32, grain=0.10),
        dark=material("dark", (0.006, 0.006, 0.007), rough=0.70, spec=0.2),
        satin=material("satin", (0.010, 0.010, 0.011), rough=0.32, spec=0.45),
        rubber=material("rubber", (0.012, 0.012, 0.013), rough=0.80, spec=0.2),
        stick=material("stick", STICK[0], rough=0.55, spec=0.22, grain=0.10),
        metal=material("metal", (0.66, 0.67, 0.68), rough=0.30, metal=1.0),
        gold=material("gold", (1.0, 0.72, 0.30), rough=0.34, metal=1.0),
        ink=material("ink", STICK[1], rough=0.65, spec=0.2),
        front_glass=glass("front_glass", film=430),
        inner_glass=glass("inner_glass", tint=(0.62, 0.80, 1.0), film=320),
    )


# --------------------------------------------------------------------------------------------- solids
def finish(me, mat, sharp=32):
    me.materials.append(mat)
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(sharp))
    return me


def add(name, me, parent=None):
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    o.parent = parent
    return o


def arc(cr, cy, r, a0, a1, n=8):
    """Points of an arc in the (radius, along-the-axis) plane; angles in degrees from the radius direction."""
    return [(cr + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)), cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n)))
            for i in range(n + 1)]


def lathe(name, profile, mat, parent=None, seg=256, closed=False, sharp=32, centre=(0, 0), axis="y"):
    """Turn a profile [(radius, along)] round an axis. closed joins the last point to the first (a hollow ring)."""
    bm = bmesh.new()
    rings = []
    for r, a in profile:
        if r < 1e-6:
            rings.append([bm.verts.new(_place(0, 0, a, centre, axis))])
        else:
            rings.append([bm.verts.new(_place(r * math.cos(2 * math.pi * i / seg), r * math.sin(2 * math.pi * i / seg), a, centre, axis))
                          for i in range(seg)])
    pairs = list(zip(rings, rings[1:])) + ([(rings[-1], rings[0])] if closed else [])
    for p, q in pairs:
        for i in range(seg):
            j = (i + 1) % seg
            f = [p[i % len(p)], p[j % len(p)], q[j % len(q)], q[i % len(q)]]
            f = [v for k, v in enumerate(f) if v not in f[:k]]
            if len(f) > 2:
                bm.faces.new(f)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return add(name, finish(me, mat, sharp), parent)


def _place(u, v, a, centre, axis):
    if axis == "y":
        return ((centre[0] + u) * MM, a * MM, (centre[1] + v) * MM)
    return ((centre[0] + u) * MM, (centre[1] + v) * MM, a * MM)


def sheet(name, outline, holes, thick, mat, parent=None, bevel=0.25, matrix=None):
    """A flat plate with holes: outlines are lists of (x, y) in millimetres; the edges get a small round."""
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions, cu.fill_mode = "2D", "BOTH"
    cu.extrude, cu.bevel_depth, cu.bevel_resolution = (thick / 2 - bevel) * MM, bevel * MM, 2
    cu.offset = -bevel * MM                               # the round eats into the plate, it does not add to it
    for pts in [outline] + holes:
        s = cu.splines.new("POLY")
        s.points.add(len(pts) - 1)
        for p, (x, y) in zip(s.points, pts):
            p.co = (x * MM, y * MM, 0, 1)
        s.use_cyclic_u = True
    o = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.view_layer.update()
    me = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(o)
    bpy.data.curves.remove(cu)
    me.materials.clear()
    out = add(name, finish(me, mat, 40), parent)
    if matrix is not None:
        out.matrix_local = matrix
    return out


def circle(r, cx=0.0, cy=0.0, n=256):
    return [(cx + r * math.cos(2 * math.pi * i / n), cy + r * math.sin(2 * math.pi * i / n)) for i in range(n)]


def rounded(w, h, r, n=10):
    """A rectangle w by h about the origin with corner radius r."""
    pts = []
    for cx, cy, a in ((w / 2 - r, h / 2 - r, 0), (-w / 2 + r, h / 2 - r, 90), (-w / 2 + r, -h / 2 + r, 180), (w / 2 - r, -h / 2 + r, 270)):
        pts += [(cx + r * math.cos(math.radians(a + 90 * i / n)), cy + r * math.sin(math.radians(a + 90 * i / n))) for i in range(n + 1)]
    return pts


def box(name, lo, hi, mat, parent=None, bevel=0.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1)
    for v in bm.verts:
        v.co = Vector([(lo[i] + hi[i]) / 2 * MM + v.co[i] * (hi[i] - lo[i]) * MM for i in range(3)])
    if bevel:
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel * MM, segments=3, affect="EDGES", profile=0.5)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return add(name, finish(me, mat), parent)


# front plates are drawn flat, then stood up to face -y
def facing(y, up=0.0):
    return Matrix.Translation((0, y * MM, up * MM)) @ Matrix.Rotation(math.radians(90), 4, "X")


# ------------------------------------------------------------------------------------------ projector
def grille_slots():
    """The slots in the front plate: straight rows, ending on a circle at the rim and on one round the lens."""
    slots, pitch, high, rim = [], 4.2, 2.2, 40.3
    for i in range(18):
        z0 = -35.7 + i * pitch - high / 2
        zs = [z0 + high * k / 8 for k in range(9)]
        out = [math.sqrt(rim ** 2 - z ** 2) for z in zs]
        gap = [BEZEL ** 2 - (z - LENS_UP) ** 2 for z in zs]
        if max(gap) <= 0:
            slots.append([(-x, z) for x, z in zip(out, zs)] + [(x, z) for x, z in reversed(list(zip(out, zs)))])
            continue
        inner = [math.sqrt(max(g, 0.0)) for g in gap]
        inner = [max(x, 1.6) for x in inner]              # a rib where the ring only just touches the row
        slots.append([(x, z) for x, z in zip(inner, zs)] + [(x, z) for x, z in reversed(list(zip(out, zs)))])
        slots.append([(-x, z) for x, z in zip(out, zs)] + [(-x, z) for x, z in reversed(list(zip(inner, zs)))])
    return slots


def sector(name, r0, r1, y0, y1, a0, a1, n=24):
    """A piece of a thick tube, for cutting the focus-wheel window; angles from straight up towards +x."""
    bm = bmesh.new()
    grid = []
    for i in range(n + 1):
        a = math.radians(a0 + (a1 - a0) * i / n)
        grid.append([bm.verts.new((r * math.sin(a) * MM, y * MM, r * math.cos(a) * MM)) for r, y in ((r0, y0), (r1, y0), (r1, y1), (r0, y1))])
    for p, q in zip(grid, grid[1:]):
        for k in range(4):
            bm.faces.new((p[k], p[(k + 1) % 4], q[(k + 1) % 4], q[k]))
    bm.faces.new(grid[0])
    bm.faces.new(grid[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return add(name, me)


def body(s, parent):
    along = [(R, y) for y in range(int(FRONT) + 4, int(REAR) - 14, 4)]
    outer = (arc(R - WALL + 0.7, FRONT + 0.7, 0.7, 180, 270, 6) + arc(R - 0.9, FRONT + 0.9, 0.9, -90, 0, 6) + along +
             arc(R - 14, REAR - 14, 14, 0, 90, 24) + [(20, REAR), (0, REAR)])
    inner = [(0, REAR - WALL), (R - 15, REAR - WALL), (R - WALL, REAR - 14)] + [(R - WALL, y) for _, y in reversed(along)]
    shell = lathe("body", outer + inner, s["shell"], parent, closed=True)
    cutter = sector("window", 36, 52, FRONT + 5.0, FRONT + 15.0, 27, 55)
    m = shell.modifiers.new("window", "BOOLEAN")
    m.object, m.operation, m.solver = cutter, "DIFFERENCE", "EXACT"
    b = shell.modifiers.new("edges", "BEVEL")
    b.width, b.segments, b.limit_method, b.angle_limit = 0.5 * MM, 3, "ANGLE", math.radians(50)
    bpy.context.view_layer.update()
    me = bpy.data.meshes.new_from_object(shell.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    shell.modifiers.clear()
    shell.data = me
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(40))
    bpy.data.objects.remove(cutter)

    # the focus wheel behind its window: a ring of teeth round the lens
    teeth = []
    for i in range(132):
        for f, r in ((0.00, 38.6), (0.30, 38.6), (0.42, 40.4), (0.88, 40.4)):
            a = 2 * math.pi * (i + f) / 132
            teeth.append((r * math.cos(a), r * math.sin(a)))
    sheet("focus wheel", teeth, [circle(30, n=96)], 9.0, s["satin"], parent, bevel=0.15, matrix=facing(FRONT + 10.0, 3.0))

    sheet("front plate", circle(R - WALL - 0.15), [circle(OPENING, 0, LENS_UP)] + grille_slots(), 2.4, s["plate"], parent,
          bevel=0.22, matrix=facing(FRONT + 2.6))
    lathe("behind the plate", [(R - WALL - 0.1, FRONT + 3.2), (R - WALL - 0.1, FRONT + 6.0), (24.0, FRONT + 14.8)], s["dark"], parent)
    lathe("lens housing", [(24.2, FRONT + 14.6), (OPENING + 1.6, FRONT + 14.8), (OPENING + 1.6, FRONT + 3.0)], s["dark"], parent, centre=(0, LENS_UP))
    lathe("housing back", [(24.2, FRONT + 14.7), (24.2, FRONT + 36.0), (0, FRONT + 36.0)], s["dark"], parent, centre=(0, LENS_UP))


def lens(s, parent):
    at = (0, LENS_UP)
    y = FRONT + 1.4
    # the mount: a rounded lip, then a black throat with fine steps that swallow stray light
    throat = [(OPENING + 0.6, y + 2.5), (OPENING + 0.6, y - 0.2)] + arc(OPENING - 0.2, y - 0.2, 0.8, 0, -180, 10)
    r, d = OPENING - 1.0, y + 0.6
    while d < y + 8.0:
        throat += [(r, d), (r - 0.36, d + 0.10)]
        r, d = r - 0.36, d + 0.72
    throat += [(18.4, y + 8.2), (18.4, y + 12.0), (17.0, y + 12.4)]
    lathe("lens mount", throat, s["satin"], parent, centre=at, sharp=20)
    # the front element: a domed glass, its rim 9 mm down the throat
    dome, rad = [], 24.0
    for i in range(25):
        a = math.asin(18.0 / rad) * i / 24
        dome.append((rad * math.sin(a), y + 2.6 + rad * (1 - math.cos(a))))
    back = [(18.0, y + 11.0), (15.5, y + 11.2), (10.0, y + 9.9), (5.0, y + 9.3), (0, y + 9.1)]
    lathe("front element", dome + back, s["front_glass"], parent, centre=at, sharp=25)
    # rings and a second element further in
    lathe("inner barrel", [(18.2, y + 12.2), (15.4, y + 12.6), (15.4, y + 15.0), (13.4, y + 15.3), (13.4, y + 18.0), (11.6, y + 18.3),
                           (11.6, y + 23.0), (9.6, y + 23.2), (9.6, y + 30.0)], s["satin"], parent, centre=at, sharp=20)
    lathe("lit inside", [(15.2, y + 15.6), (12.0, y + 17.4), (8.0, y + 18.8), (4.0, y + 19.6), (0, y + 19.9)], inside_glow(at), parent, centre=at)
    dome2 = [(17.0 * math.sin(a), y + 11.6 + 17.0 * (1 - math.cos(a))) for a in [math.asin(13.0 / 17.0) * i / 20 for i in range(21)]]
    lathe("second element", dome2 + [(13.0, y + 18.6), (0, y + 18.6)], s["inner_glass"], parent, centre=at, sharp=25)
    for r, d in ((15.3, 14.6), (13.3, 17.6)):             # the bright edges of the elements
        lathe("element edge", [(r, y + d), (r - 0.28, y + d - 0.05), (r - 0.3, y + d + 0.3)], s["metal"], parent, centre=at)


def stand(s, parent):
    outer, inner, high = 54.0, 45.0, 5.0
    lathe("foot", [(outer - 1.2, 0), (outer - 1.2, 0.7), (inner + 1.2, 0.7), (inner + 1.2, 0)], s["rubber"], parent, closed=True, axis="z")
    lathe("base ring", [(outer - 0.3, 0.6), (outer, 0.9)] + arc(outer - 1.3, high - 1.3, 1.3, 0, 90, 8) + arc(inner + 0.9, high - 0.9, 0.9, 90, 180, 8) +
          [(inner, 0.9), (inner + 0.3, 0.6)], s["shell"], parent, closed=True, axis="z")
    wide, thick, gap = 17.0, 4.2, 2.3
    top = [(8.5 * math.cos(math.radians(a)), PIVOT_Z + 8.5 * math.sin(math.radians(a))) for a in range(0, 181, 6)]
    outline = top + [(-wide / 2, high - 1.0), (wide / 2, high - 1.0)]
    for side in (1, -1):
        x = side * (R + gap + thick / 2)
        # drawn in (y, z), stood up across x
        turn = Matrix(((0, 0, 1, x * MM), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
        sheet("arm", outline, [], thick, s["shell"], parent, bevel=0.7, matrix=turn)
        face = side * (R + gap + thick)
        for name, r, x0, x1, mat in (("pivot groove", 5.9, -0.5, 0.03, s["dark"]), ("pivot cap", 5.6, -0.5, 0.35, s["shell"]),
                                     ("hub", 10.0, -thick - gap - 0.6, -thick + 0.2, s["shell"])):
            o = lathe(name, [(0, x0), (r, x0)] + ([(r, x1 - 0.2)] + arc(r - 0.2, x1 - 0.2, 0.2, 0, 90, 4) if name == "pivot cap" else [(r, x1)]) + [(0, x1)],
                      mat, parent, seg=96)
            o.matrix_local = Matrix.Translation((face * MM, 0, PIVOT_Z * MM)) @ Matrix.Rotation(math.radians(-90 * side), 4, "Z")
        for k in (-1, 0, 1):                              # the ribs on the inside of each arm
            a, b = sorted((side * (R + gap - 0.7), side * (R + gap + 0.3)))
            box("rib", (a, k * 4.4 - 0.7, high + 0.5), (b, k * 4.4 + 0.7, PIVOT_Z - 14), s["shell"], parent, bevel=0.25)


def projector(s, turn, tip):
    root = bpy.data.objects.new("projector", None)
    bpy.context.scene.collection.objects.link(root)
    tube = bpy.data.objects.new("tube", None)
    bpy.context.scene.collection.objects.link(tube)
    tube.parent = root
    body(s, tube)
    lens(s, tube)
    stand(s, root)
    tube.matrix_local = Matrix.Translation((0, 0, PIVOT_Z * MM)) @ Matrix.Rotation(math.radians(-tip), 4, "X")
    root.rotation_euler = (0, 0, math.radians(turn))
    return root


# ----------------------------------------------------------------------------------------- USB stick
def usb_stick(s, at, turn, font=None):
    """A plain USB stick lying on the table, its plug towards +y."""
    root = bpy.data.objects.new("usb stick", None)
    bpy.context.scene.collection.objects.link(root)
    w, long, high = 18.5, 41.0, 8.2
    hole = [(x, y - long / 2 + 6.0) for x, y in rounded(9.0, 3.6, 1.79)]
    sheet("stick body", rounded(w, long, 3.2), [hole], high, s["stick"], root, bevel=1.1, matrix=Matrix.Translation((0, 0, high / 2 * MM)))
    z, pw, ph, pl, y0 = high / 2, 12.0, 4.5, 12.2, long / 2 - 0.4
    for lo, hi in (((-pw / 2, y0, z + ph / 2 - 0.32), (pw / 2, y0 + pl, z + ph / 2)), ((-pw / 2, y0, z - ph / 2), (pw / 2, y0 + pl, z - ph / 2 + 0.32)),
                   ((-pw / 2, y0, z - ph / 2), (-pw / 2 + 0.32, y0 + pl, z + ph / 2)), ((pw / 2 - 0.32, y0, z - ph / 2), (pw / 2, y0 + pl, z + ph / 2))):
        box("plug", lo, hi, s["metal"], root, bevel=0.10)
    for x in (-2.9, 2.9):                                 # the two square holes in the plug
        box("plug hole", (x - 1.15, y0 + 5.2, z + ph / 2 - 0.1), (x + 1.15, y0 + 7.4, z + ph / 2 + 0.012), s["dark"], root)
    box("tongue", (-5.6, y0, z - 1.9), (5.6, y0 + pl - 0.5, z - 0.1), s["dark"], root, bevel=0.1)
    for x, reach in ((-3.5, 0.9), (-1.0, 1.9), (1.0, 1.9), (3.5, 0.9)):
        box("contact", (x - 0.5, y0 + 2, z - 0.12), (x + 0.5, y0 + pl - reach, z - 0.02), s["gold"], root)
    cu = bpy.data.curves.new("label", "FONT")
    cu.body, cu.size, cu.align_x, cu.align_y, cu.extrude = "LINUX", 8.4 * MM, "CENTER", "CENTER", 0.012 * MM
    cu.space_character = 1.08
    if font and os.path.exists(font):
        cu.font = bpy.data.fonts.load(font)
    o = bpy.data.objects.new("label", cu)
    bpy.context.scene.collection.objects.link(o)
    cu.materials.append(s["ink"])
    o.parent = root
    o.matrix_local = Matrix.Translation((0, 4.6 * MM, (high + 0.012) * MM)) @ Matrix.Rotation(math.radians(-90), 4, "Z")
    root.location = (at[0] * MM, at[1] * MM, 0)
    root.rotation_euler = (0, 0, math.radians(turn))
    return root


# --------------------------------------------------------------------------------------------- studio
def everything(root):
    out = [root] if root.type != "EMPTY" else []
    for c in root.children:
        out += everything(c)
    return out


def bounds(objs):
    bpy.context.view_layer.update()
    pts = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    return Vector([min(p[i] for p in pts) for i in range(3)]), Vector([max(p[i] for p in pts) for i in range(3)])


def points(o):
    me, m = o.data, np.array(o.matrix_world)
    if not hasattr(me, "vertices"):
        co = np.array([tuple(c) for c in o.bound_box])
    else:
        co = np.empty(len(me.vertices) * 3)
        me.vertices.foreach_get("co", co)
        co = co.reshape(-1, 3)
    return co @ m[:3, :3].T + m[:3, 3]


def studio(centre, radius, lenses, flat):
    """A dark table that fades away, one big soft light from the front left, a cool edge light from behind and
    a weak warm fill: the same set-up as for circuit boards, turned down for a white subject."""
    scene = bpy.context.scene
    w = bpy.data.worlds.new("studio")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.010, 0.014, 0.026, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.12
    scene.world = w
    bpy.ops.mesh.primitive_plane_add(size=radius * 60, location=(centre.x, centre.y, -0.0001))
    floor = bpy.context.object
    floor.name = "table"
    floor.data.materials.append(material("table", (0.007, 0.010, 0.022), rough=0.42, spec=0.30))

    def area(name, loc, size, power, color=(1, 1, 1), aim=0.35):
        d = bpy.data.lights.new(name, "AREA")
        d.shape, d.size, d.size_y, d.color = "RECTANGLE", size[0] * radius, size[1] * radius, color
        d.spread = math.radians(140)
        o = bpy.data.objects.new(name, d)
        scene.collection.objects.link(o)
        o.location = centre + Vector(loc) * radius
        target = centre + Vector((0, 0, aim * radius))
        d.energy = power * (o.location - target).length_squared
        o.rotation_euler = (target - o.location).to_track_quat("-Z", "Y").to_euler()
        return o

    key = area("key", (-2.0, -2.0, 2.7), (2.4, 2.4), 11)
    rim = area("rim", (1.4, 3.2, 1.3), (4.0, 0.8), 11, color=(0.72, 0.84, 1.0))
    fill = area("fill", (3.2, -1.4, 1.2), (2.2, 2.2), 2.6, color=(1.0, 0.94, 0.86))
    top = area("top", (-0.4, 1.4, 3.6), (2.4, 2.4), 3.2)
    # the edge light does not touch the table or the USB stick (their flat tops would mirror it into the camera), and
    # the big lights are not mirrored in the lens, which gets one small window of its own
    window = area("window in the lens", (-2.6, -2.6, 2.2), (0.75, 0.95), 5, color=(0.92, 0.96, 1.0))
    link(rim, [floor] + flat, "EXCLUDE")
    for lamp in (key, fill, top):
        link(lamp, lenses, "EXCLUDE")
    link(window, lenses, "INCLUDE")


def link(lamp, objs, state):
    coll = bpy.data.collections.new("%s: %s" % (lamp.name, state.lower()))
    for o in objs:
        coll.objects.link(o)
    lamp.light_linking.receiver_collection = coll
    for c in coll.collection_objects:
        c.light_linking.link_state = state


def camera(objs, spec):
    """Look at the middle of the subject and back off until all of it is in frame."""
    scene = bpy.context.scene
    cam = bpy.data.cameras.new("cam")
    cam.lens, cam.sensor_width, cam.sensor_fit = spec["lens"], 36, "HORIZONTAL"
    cam.clip_start, cam.clip_end = 0.005, 50
    ob = bpy.data.objects.new("cam", cam)
    scene.collection.objects.link(ob)
    scene.camera = ob
    scene.render.resolution_x, scene.render.resolution_y = spec["size"]
    az, el = math.radians(spec["azimuth"]), math.radians(spec["elevation"])
    towards = Vector((math.sin(az) * math.cos(el), -math.cos(az) * math.cos(el), math.sin(el)))
    ob.rotation_euler = towards.to_track_quat("Z", "Y").to_euler()
    bpy.context.view_layer.update()
    right, up = ob.matrix_world.to_3x3() @ Vector((1, 0, 0)), ob.matrix_world.to_3x3() @ Vector((0, 1, 0))
    pts = np.concatenate([points(o) for o in objs])
    side, high, near = pts @ np.array(right), pts @ np.array(up), pts @ np.array(towards)
    tan_h = 18 / cam.lens
    tan_v = tan_h * spec["size"][1] / spec["size"][0]
    x, y, z = (side.min() + side.max()) / 2, (high.min() + high.max()) / 2, float(near.mean())
    for _ in range(6):                                    # back off until it fits, centre what the lens sees, again
        m = spec["margin"]
        dist = max((abs(side - x) * m / tan_h + near - z).max(), (abs(high - y) * m / tan_v + near - z).max())
        sx, sy = (side - x) / (dist + z - near), (high - y) / (dist + z - near)
        x, y = x + (sx.min() + sx.max()) / 2 * dist, y + (sy.min() + sy.max()) / 2 * dist
    target = right * float(x) + up * float(y) + towards * z
    dist = float(dist)
    ob.location = target + towards * dist
    return ob


def renderer(preview, samples, crop=None):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    c = scene.cycles
    c.device = "CPU"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for kind in ("METAL", "OPTIX", "CUDA", "HIP", "ONEAPI"):
        try:
            prefs.compute_device_type = kind
        except TypeError:
            continue
        prefs.get_devices()
        if [d for d in prefs.devices if d.type == kind]:
            for d in prefs.devices:
                d.use = d.type == kind
            c.device = "GPU"
            break
    c.samples = samples or (32 if preview else 200)
    c.use_adaptive_sampling, c.adaptive_threshold, c.use_denoising = True, 0.05 if preview else 0.01, True
    c.max_bounces, c.glossy_bounces, c.transmission_bounces, c.transparent_max_bounces = 16, 8, 14, 16
    c.caustics_reflective = c.caustics_refractive = False
    c.sample_clamp_indirect = 6
    v = scene.view_settings
    v.view_transform, v.look, v.exposure = "AgX", "AgX - Medium High Contrast", 0.45
    scene.render.image_settings.file_format = "PNG" if preview or crop else "JPEG"
    scene.render.image_settings.quality = 93
    for field in dir(scene.render):                       # no date, file name or computer name in the picture
        if field.startswith("use_stamp"):
            setattr(scene.render, field, False)
    if preview and not crop:
        scene.render.resolution_percentage = 42
    if crop:                                              # left, top, right, bottom as fractions of the picture
        r = scene.render
        r.use_border = r.use_crop_to_border = True
        r.border_min_x, r.border_max_y, r.border_max_x, r.border_min_y = crop[0], 1 - crop[1], crop[2], 1 - crop[3]


def shoot(name, out, preview, samples, font, crop=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    spec, s = SHOTS[name], surfaces()
    items = {"projector": projector(s, spec["turn"], spec["tip"])}
    if spec["stick"]:
        items["usb stick"] = usb_stick(s, (78, -104), 74, font)
    lo, hi = bounds([o for i in items.values() for o in everything(i)])
    centre = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 0))
    studio(centre, 0.11, [o for o in everything(items["projector"]) if "element" in o.name and "edge" not in o.name],
           everything(items["usb stick"]) if "usb stick" in items else [])
    cam = camera([o for i in items.values() for o in everything(i)], spec)
    renderer(preview, samples, crop)
    scene = bpy.context.scene
    scene.render.filepath = os.path.join(out, name + ("-crop.png" if crop else ".png" if preview else ".jpg"))
    bpy.ops.render.render(write_still=True)
    where = {}                                            # where things ended up in the picture, for the captions
    for key, root in items.items():
        a, b = bounds(everything(root))
        seen = [world_to_camera_view(scene, cam, Vector((x, y, z))) for x in (a.x, b.x) for y in (a.y, b.y) for z in (a.z, b.z)]
        where[key] = [min(p.x for p in seen), 1 - max(p.y for p in seen), max(p.x for p in seen), 1 - min(p.y for p in seen)]
    with open(os.path.join(out, name + ".json"), "w") as f:
        json.dump(where, f, indent=1)
    print("[render] %s on %s" % (scene.render.filepath, scene.cycles.device), flush=True)


def main():
    ap = argparse.ArgumentParser(prog="render-projector.py")
    ap.add_argument("--out", required=True)
    ap.add_argument("--shots", default="projector", help="projector (the README's picture), front, or all")
    ap.add_argument("--preview", action="store_true", help="half size, few samples")
    ap.add_argument("--samples", type=int)
    ap.add_argument("--font", help="a .ttf for the label on the stick")
    ap.add_argument("--crop", help="only this part, at full size: left,top,right,bottom from 0 to 1")
    a = ap.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    os.makedirs(a.out, exist_ok=True)
    for name in SHOTS if a.shots == "all" else a.shots.split(","):
        shoot(name, a.out, a.preview, a.samples, a.font, [float(x) for x in a.crop.split(",")] if a.crop else None)


if __name__ == "__main__":
    main()
