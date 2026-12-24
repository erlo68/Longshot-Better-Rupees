# Better Rupees

[Download the mod](https://github.com/erlo68/Longshot-Better-Rupees/releases/latest) · [Settings guide](mod/DESCRIPTION.md) · [Report an issue](https://github.com/erlo68/Longshot-Better-Rupees/issues)

Better Rupees gives Longshot’s six pickup colors and silver puzzle tokens a refractive glass finish. It changes the material on the game’s original mesh. The facets, internal reflections and colored light change as the rupee turns.

![Green, blue, red, purple, silver and gold pickups with Better Rupees on the Castle Town drawbridge](docs/better-rupees.png)

<details>
<summary>Compare the original material on the same pickups</summary>

![The original material on the same group of pickups](docs/original.png)

Both frames are from a single session on Windows nightly 1945. The pickups keep spinning between captures.

</details>

## Install

1. Use a Longshot build with [material replacement and preloading](https://git.magicbean.dev/MagicBeanDev/Longshot/pulls/4504). Windows nightly 1945 is a tested build.
2. Download the `.lsmod` from **Releases**. Add it to the profile you play in and disable older Glass Rupees, Crystal Cut or local Better Rupees builds. The public package uses `erlo68/better-rupees` and has its own settings.
3. Review the permissions, enable the mod and restart Longshot. The restart lets the game load the opaque silver actor used by the spawn button.
4. Open **Insert → Mods → Better Rupees**. Turn **Original rupees** on and off to compare the same pickups in place.

## Tune the glass

Start with **Interior cut** and **Glass color**. Turn **Internal cuts** off for a simpler stone that keeps outer reflections with raytracing enabled. **Echo finish** gives each color a more saturated center. For clear glass, turn that finish off and lower **Glass color**.

**Raytracing settings** controls the paths through the stone, including dispersion, internal reflections and caustics. This runs in the shaders and needs no hardware ray tracing. **Exterior light** adds bloom and colored light on the ground. Try switching it off first if crowded scenes are slow.

**Spawn rupees** places one to eight real pickups around Link. They can affect your balance if collected. Choose a color or use Random. No pickups spawn unless you press the button. The mod is configured for the host in multiplayer.

## Permissions

| Permissions | Use |
| --- | --- |
| `gfx.material`, `gfx.shader` | Preload the glass, replace matching draws and add exterior lighting. |
| `state.read`, `actors.read` | Locate the player, camera and nearby pickups for placement and lighting. |
| `actors.spawn`, `content.add` | Place pickups on request and define the opaque silver variant from the installed game. |
| `ui.settings`, `storage` | Display the controls and remember the advanced settings. |

## Limits

- The glass stays at full coverage during the game’s blended pickup fades. Switching to the stock material preserves the opaque actor for silver pickups created by the mod.
- Ray-traced water reflections can omit the replacement color. Refraction uses the scene available on screen.
- Exterior lighting covers up to 64 nearby pickups. Longshot’s effect budget is shared with other mods. The pickup material can still work if exterior effects are unavailable.

## Check and package

Run these commands from the repository root with Longshot’s builder on your PATH and `tsgo` available for type checking.

```powershell
Longshot.exe mod types mod
Longshot.exe mod check mod --types
Longshot.exe mod shaders mod
Longshot.exe mod shaders mod --check
Longshot.exe mod test mod
Longshot.exe mod pack mod
```

Only the contents of [mod](mod/) are inputs to the packer. Generated types, compiled shader caches and the package stay out of Git.

The mod source is licensed under [GPL-3.0-or-later](LICENSE). Screenshots illustrate the game in use. The package includes no game models, textures or saves.
