// Presentation: the last texture of the frame goes to the CAMetalLayer.

#if RYUJINX

using Ryujinx.Common.Configuration;
using Ryujinx.Common.Logging;
using Ryujinx.Graphics.GAL;
using System;

namespace Ryujinx.Graphics.Metal
{
    public sealed class MetalWindow : IWindow
    {
        private readonly IMetalBackend _backend;
        private readonly MetalDevice _device;

        private int _width = 1280;
        private int _height = 720;

        private VSyncMode _vsync = VSyncMode.Switch;
        private AntiAliasing _antialiasing = AntiAliasing.None;
        private ScalingFilter _scaling = ScalingFilter.Bilinear;
        private float _scalingLevel;
        private float _metalFxUpscaleFactor = 2.0f;

        public MetalWindow(MetalDevice device, IMetalBackend backend)
        {
            _device = device;
            _backend = backend;
        }

        /// <summary>
        /// Gives the window the layer it draws into. The app calls this once, with
        /// the pointer of its CAMetalLayer.
        /// </summary>
        public void SetLayer(UIntPtr layer, int width, int height)
        {
            _width = width;
            _height = height;
            _backend.SetLayer(layer, width, height);
        }

        public void Present(ITexture texture, ImageCrop crop, Action swapBuffersCallback)
        {
            if (texture is not MetalTexture metal)
            {
                // Nothing to show. The frame still ends, so the game does not stall.
                swapBuffersCallback();
                return;
            }

            // The upscale and the crop are applied by MetalFX and the drawable size.
            // Until they are wired, the frame goes out at its own size.
            _ = crop;

            _backend.Present(metal.Handle, metal.Width, metal.Height);
            swapBuffersCallback();
        }

        public void SetSize(int width, int height)
        {
            _width = width;
            _height = height;
        }

        public void ChangeVSyncMode(VSyncMode vSyncMode) => _vsync = vSyncMode;

        public void SetAntiAliasing(AntiAliasing antialiasing) => _antialiasing = antialiasing;

        public void SetScalingFilter(ScalingFilter type) => _scaling = type;

        public void SetScalingFilterLevel(float level) => _scalingLevel = level;

        public void SetMetalFxUpscaleFactor(float factor) => _metalFxUpscaleFactor = factor;

        public void SetColorSpacePassthrough(bool colorSpacePassThroughEnabled)
        {
            // The layer's colour space is set by the app when it makes the layer.
        }

        /// <summary>What the window is set to, for the log and for the app's settings screen.</summary>
        public override string ToString() =>
            $"Metal {_width}x{_height}, vsync {_vsync}, {_antialiasing}, {_scaling} {_scalingLevel}, MetalFX x{_metalFxUpscaleFactor}";
    }
}

#endif
