class_name Models
extends RefCounted
## Team palettes and player color variations.

static func team_colors(team: int) -> Dictionary:
	if team == 0:
		return {
			"kit": Color(0.12, 0.35, 0.9),  # Royal Blue
			"alt": Color(1.0, 1.0, 1.0),    # White
			"accent": Color(0.1, 0.25, 0.7),
			"name": "NORTH SIDE"
		}
	return {
		"kit": Color(0.9, 0.15, 0.1),   # Flame Red
		"alt": Color(0.1, 0.1, 0.1),    # Black
		"accent": Color(0.7, 0.1, 0.05),
		"name": "SOUTH SIDE"
	}

static func player_colors(idx: int, team: int) -> Dictionary:
	var team_pal := team_colors(team)
	var skins := [
		Color(0.92, 0.76, 0.62), Color(0.82, 0.61, 0.45),
		Color(0.65, 0.45, 0.3),  Color(0.45, 0.3, 0.2),
		Color(0.35, 0.2, 0.12),  Color(0.88, 0.68, 0.52)
	]
	var hairs := [
		Color(0.1, 0.08, 0.07), Color(0.2, 0.14, 0.1),
		Color(0.4, 0.25, 0.15), Color(0.05, 0.05, 0.05)
	]
	return {
		"kit": team_pal.kit,
		"alt": team_pal.alt,
		"accent": team_pal.accent,
		"skin": skins[idx % skins.size()],
		"hair": hairs[(idx * 3) % hairs.size()],
		"shoe": [Color.WHITE, Color.BLACK, team_pal.kit][idx % 3]
	}

static func ball_style() -> Dictionary:
	return {
		"base": Color(0.85, 0.42, 0.15),
		"seam": Color(0.15, 0.1, 0.08),
		"glow": Color(1.0, 0.6, 0.2, 0.4)
	}
