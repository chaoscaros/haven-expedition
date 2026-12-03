"""Author broad cloth ease on the continuous bind-pose jacket, before trims.

The deformation is baked into existing vertices. Skeleton, skin weights,
topology, hand contact and the first-person cut remain unchanged. The full
jacket is shaped before the first-person sleeve copy and before ray-projected
pocket/placket construction, so both views share the same cloth surface.
"""
import math


MAX_SHAPE_DISPLACEMENT = .012


def smoothstep(low, high, value):
    t = max(0.0, min(1.0, (value - low) / (high - low)))
    return t * t * (3.0 - 2.0 * t)


def bell(value, center, width):
    return math.exp(-.5 * ((value - center) / width) ** 2)


def fold(value, center, width):
    # A raised fold with broad shallow troughs; no repeated all-over noise.
    return bell(value, center, width) - .34 * bell(value, center, width * 2.4)


def apply_garment_shape(arm, jacket):
    jacket.data.update()
    before = [v.co.copy() for v in jacket.data.vertices]
    normals = [v.normal.copy() for v in jacket.data.vertices]
    bones = arm.data.bones
    group_names = {g.index: g.name for g in jacket.vertex_groups}
    regions = {'sleeve_ease': 0, 'elbow_drape': 0, 'cuff_gather': 0, 'waist_drape': 0}
    changed = 0
    maximum = 0.0
    squared = 0.0
    for vertex, point, normal in zip(jacket.data.vertices, before, normals):
        weights = {group_names[g.group]: g.weight for g in vertex.groups}
        components = dict.fromkeys(regions, 0.0)
        for side in ('L', 'R'):
            arm_weight = weights.get('UpperArm_' + side, 0.0) + weights.get('Forearm_' + side, 0.0)
            if arm_weight < .01:
                continue
            shoulder = bones['UpperArm_' + side].head_local
            elbow = bones['Forearm_' + side].head_local
            wrist = bones['Hand_' + side].head_local
            upper = (elbow - shoulder).normalized()
            lower_vector = wrist - elbow
            lower = lower_vector.normalized()
            length = lower_vector.length
            bend_axis = (upper + lower).normalized()
            inside = (lower - upper).normalized()
            across = bend_axis.cross(inside).normalized()
            from_elbow = point - elbow
            along = from_elbow.dot(lower)
            to_wrist = along - length
            radius = (from_elbow - lower * along).length
            # A little loft between elbow and cuff. Taper completely before
            # the wrist opening, preserving the accepted hand/sleeve join.
            sleeve = smoothstep(-.04, .025, along) * (1.0 - smoothstep(-.075, -.028, to_wrist))
            shell = smoothstep(.015, .032, radius) * (1.0 - smoothstep(.10, .14, radius))
            components['sleeve_ease'] += arm_weight * shell * sleeve * .0055

            local_along = from_elbow.dot(bend_axis)
            local_side = from_elbow.dot(across)
            compression_side = smoothstep(-.018, .035, from_elbow.dot(inside))
            elbow_window = math.exp(-(local_along / .115) ** 4)
            diagonal = local_along + local_side * .32
            # Broad oblique folds, supported by the elbow rather than straight
            # rings around the arm. Small left/right variation avoids a stamp.
            shift = .004 if side == 'L' else -.003
            components['elbow_drape'] += arm_weight * compression_side * elbow_window * (
                .0080 * fold(diagonal, -.046 + shift, .018)
                - .0040 * fold(diagonal, .016 + shift, .021))

            # Two unequal gathers above the cuff. Nothing at the palm changes.
            cuff_window = 1.0 - smoothstep(-.040, -.020, to_wrist)
            angular = .65 + .35 * compression_side
            components['cuff_gather'] += arm_weight * shell * cuff_window * angular * (
                .0065 * fold(to_wrist + local_side * .28, -.061, .012)
                - .0030 * fold(to_wrist - local_side * .17, -.103, .017))

        torso_weight = weights.get('Torso', 0.0) + weights.get('Pelvis', 0.0)
        # Fabric hangs from shoulder/chest and gathers above the hem at the
        # side seams. Leave the central zipper, neck and FP centre untouched.
        side_mask = smoothstep(.075, .15, abs(point.x)) * (1.0 - smoothstep(.22, .29, abs(point.x)))
        height_mask = smoothstep(.91, .955, point.z) * (1.0 - smoothstep(1.18, 1.26, point.z))
        torso_mask = 1.0 - smoothstep(.135, .19, abs(point.y))
        asymmetry = .007 if point.x > 0 else -.004
        diagonal = point.z + .23 * point.y + .13 * (abs(point.x) - .15)
        components['waist_drape'] = torso_weight * side_mask * height_mask * torso_mask * (
            .010 * fold(diagonal, 1.016 + asymmetry, .021)
            - .0045 * fold(diagonal, 1.083 + asymmetry, .026))

        amount = max(-MAX_SHAPE_DISPLACEMENT, min(MAX_SHAPE_DISPLACEMENT, sum(components.values())))
        if abs(amount) < .00005:
            continue
        vertex.co = point + normal * amount
        changed += 1
        maximum = max(maximum, abs(amount))
        squared += amount * amount
        for region, displacement in components.items():
            if abs(displacement) > .0001:
                regions[region] += 1
    jacket.data.update()
    return {
        'method': 'bind-pose garment ease before trims and FP copy; sparse directional folds on existing skin',
        'changed_vertices': changed,
        'max_displacement_m': maximum,
        'rms_displacement_m': math.sqrt(squared / max(1, changed)),
        'limit_m': MAX_SHAPE_DISPLACEMENT,
        'region_vertices': regions,
        'topology_and_weights_unchanged': True,
        'source': 'project-authored analytic garment shape; existing CC0 MakeHuman clothing envelope',
    }
