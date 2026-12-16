# Map style mockup

Throwaway Godot project that renders the living room in three looks, to choose a visual
direction for the maps (thread "Make maps more sophisticated", 2026-12-16):

- `current`: the game's World.build, as it is today
- `toon`: rounded "realistic" furniture shapes, banded cel shading, screen-space ink outlines
- `real`: same shapes, PBR materials with procedural textures, SDFGI + SSAO + SSIL (stand-in for baked lightmaps)

Run (Linux, headless, software Vulkan works):

    cp ../../game/scripts/world.gd .
    STYLE=toon VIEW=0 SHOT=/tmp/toon_0.png xvfb-run -a godot --path . --rendering-driver vulkan

VIEW is 0, 1 or 2. Nothing here is used by the game.
