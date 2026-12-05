class_name TextureCropUtil
extends RefCounted

## Shared texture cropping for UI art. The source tiles carry a few px
## of transparent padding that would otherwise show as gaps/letterboxing;
## these helpers trim to opaque pixels so controls can size to the art.
## Stateless and tree-free.

## Crops an Image to its opaque bounding box; returns the original when
## the art already fills the canvas or has no measurable opaque region.
static func crop_to_opaque(img: Image) -> Image:
	if img == null:
		return null
	var used := img.get_used_rect()
	if used.size.x > 0 and used.size.y > 0 and used.size != img.get_size():
		return img.get_region(used)
	return img

## Loads a texture's image, crops it to opaque pixels, and rebuilds an
## ImageTexture. Returns the source untouched when the image is
## unavailable (headless / non-bitmap resources).
static func opaque_texture(src: Texture2D) -> Texture2D:
	if src == null:
		return null
	var img := src.get_image()
	if img == null:
		return src
	return ImageTexture.create_from_image(crop_to_opaque(img))

## Head+chest crop for roster portraits: keeps the top `top_fraction`
## of the sprite's opaque region as a SQUARE window horizontally centered
## on that band's opaque bbox (avatars often stand off-center in their
## PNGs), clamped inside the image.
static func portrait_crop(tex: Texture2D, top_fraction: float) -> Texture2D:
	if tex == null:
		return null
	var out := tex
	var img := tex.get_image()
	if img != null:
		var used := img.get_used_rect()
		if used.size.y > 0:
			var crop_h := clampi(int(used.size.y * top_fraction), 8, used.size.y)
			var y0 := used.position.y
			var y1 := mini(y0 + crop_h, used.position.y + used.size.y)
			var min_x := used.position.x + used.size.x
			var max_x := used.position.x - 1
			for y in range(y0, y1):
				for x in range(used.position.x, used.position.x + used.size.x):
					if img.get_pixel(x, y).a > 0.15:
						min_x = mini(min_x, x)
						max_x = maxi(max_x, x)
			var cx := (min_x + max_x) * 0.5 if max_x >= min_x \
				else used.position.x + used.size.x * 0.5
			var side := crop_h
			var rx := clampi(int(cx - side * 0.5), 0, img.get_width() - side)
			var region := Rect2i(rx, y0, side, mini(side, img.get_height() - y0))
			if region.size.x > 0 and region.size.y > 0:
				out = ImageTexture.create_from_image(img.get_region(region))
	return out
