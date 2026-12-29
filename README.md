<img src="docs/icon.png" width="88" height="88" align="right" alt="Better Rupees icon">

# Better Rupees

**Requires [Longshot nightly 1922](https://git.magicbean.dev/MagicBeanDev/Longshot/releases/tag/nightly-1922-30d179cd) or later.** Use [Launcher 2.0.0](https://git.magicbean.dev/MagicBeanDev/LongshotLauncher/releases/tag/v2.0.0) or later for a manual `.lsmod` install, or [2.2.0](https://git.magicbean.dev/MagicBeanDev/LongshotLauncher/releases/tag/v2.2.0) or later for the built-in catalog.

[Download the mod](https://github.com/erlo68/Longshot-Better-Rupees/releases/latest) · [Settings guide](mod/DESCRIPTION.md) · [Report an issue](https://github.com/erlo68/Longshot-Better-Rupees/issues)

Better Rupees gives all six rupee colors and silver puzzle tokens a refractive glass finish. Choose from eight crystal cuts and tune the tint, reflections and edge glow as you play.

![A gold rupee held aloft among six colors of faceted glass rupees](docs/better-rupees.jpg)

<details>
<summary>See the same gold rupee pickup with the original material</summary>

![The gold rupee and surrounding pickups with their original material](docs/original.jpg)

</details>

## Install

1. Select the **Nightly** channel in the launcher. Longshot 4.3.1 lacks [material replacement and preloading](https://git.magicbean.dev/MagicBeanDev/Longshot/pulls/4504).
2. Install **Better Rupees** from the catalog or add the `.lsmod` from **Releases** to the profile you play in. Disable older Glass Rupees, Crystal Cut or local Better Rupees builds. The public package uses `erlo68/better-rupees` and has its own settings.
3. Review the permissions, enable the mod and restart Longshot. The restart lets the game load the opaque silver actor used by the spawn button.
4. Open **Insert → Mods → Better Rupees** to customize the glass.

## Tune the glass

Use the D-pad or arrow keys to reach **Raytracing settings**. Press **B** or **Esc** to return to that row. Reopening the submenu restores focus to the last control you used.

Start with **Interior cut** and **Glass color**. Turn **Internal cuts** off for a simpler stone that keeps outer reflections with raytracing enabled. **Echo finish** gives each color a more saturated center. For clear glass, turn that finish off and lower **Glass color**.

Use **Raytracing settings** to adjust dispersion, internal reflections and caustics. The shaders trace light inside the stone without requiring hardware ray tracing. **Exterior light** adds bloom and colored light on the ground. Try switching it off first if crowded scenes are slow.

<details>
<summary>View the in-game settings for the Spoke cut</summary>

<img src="docs/settings.png" width="680" alt="Better Rupees settings with Spoke selected, Facet detail at 70%, Glass color at 40% and Outer edge glow at 50%">

</details>

**Spawn rupees** places one to eight collectible pickups around Link. Choose a color or use Random. Collecting them can affect your balance. Silver rupees created with this button stay opaque when you switch back to **Original rupees**. The mod runs on the host in multiplayer.

## Permissions

| Permissions | Use |
| --- | --- |
| `gfx.material`, `gfx.shader` | Preload the glass, replace matching draws and add exterior lighting. |
| `state.read`, `actors.read` | Locate the player, camera and nearby pickups for placement and lighting. |
| `actors.spawn`, `content.add` | Place pickups on request and define the opaque silver variant from the installed game. |
| `ui.settings`, `storage` | Display the controls and remember the advanced settings. |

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
