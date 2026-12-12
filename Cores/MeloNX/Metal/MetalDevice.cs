// The Metal objects, as Ryujinx sees them.
//
// Buffers and textures are created here and stay here: C# holds a native handle,
// the native shim holds the Metal object. Nothing else in the backend talks to the
// shim about objects.

#if RYUJINX

using Ryujinx.Common.Logging;
using Ryujinx.Graphics.GAL;
using Ryujinx.Graphics.Shader;
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace Ryujinx.Graphics.Metal
{
    internal sealed class MetalDevice : IDisposable
    {
        private const string Library = "peachy_metal_draw";

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern ulong pcmetal_create_buffer(IntPtr pointer, nuint size, int shared);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern void pcmetal_delete_buffer(ulong handle);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern IntPtr pcmetal_buffer_contents(ulong handle);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern nuint pcmetal_buffer_length(ulong handle);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern ulong pcmetal_create_texture(
            int format, int type, int width, int height, int depth, int levels, int layers, int usage, int shared);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern void pcmetal_delete_texture(ulong handle);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern int pcmetal_upload_texture(
            ulong handle, int level, int layer, IntPtr bytes, nuint length, int x, int y, int width, int height);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern ulong pcmetal_create_sampler(
            int minFilter, int magFilter, int mipFilter, int wrapS, int wrapT, int wrapR,
            float lodBias, float minLod, float maxLod, int compare, int maxAnisotropy, int reserved);

        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern void pcmetal_delete_sampler(ulong handle);

        private readonly Dictionary<int, ulong> _buffers = new();
        private readonly List<ulong> _textures = new();
        private readonly List<ulong> _samplers = new();
        private int _nextBuffer;

        public ulong DeviceHandle { get; private set; }

        public void Initialize()
        {
            Logger.Info?.PrintMsg(LogClass.Gpu, "Metal: device created");
        }

        // ------------------------------------------------------------------ buffers

        public BufferHandle CreateBuffer(int size)
        {
            ulong handle = pcmetal_create_buffer(IntPtr.Zero, (nuint)size, shared: 0);
            return Register(handle, size);
        }

        /// <summary>
        /// A buffer over guest memory. On iOS the guest address is a host address,
        /// so this is a no-copy view, never a copy.
        /// </summary>
        public BufferHandle CreateBuffer(nint pointer, int size)
        {
            ulong handle = pcmetal_create_buffer(pointer, (nuint)size, shared: 1);
            return Register(handle, size);
        }

        private BufferHandle Register(ulong handle, int size)
        {
            if (handle == 0)
            {
                throw new InvalidOperationException($"Metal: could not create a buffer of {size} bytes.");
            }

            int index = _nextBuffer++;
            _buffers[index] = handle;
            return (BufferHandle)index;
        }

        public ulong HandleOf(BufferHandle buffer) => _buffers[buffer.Handle];

        public void DeleteBuffer(BufferHandle buffer)
        {
            if (_buffers.Remove(buffer.Handle, out ulong handle))
            {
                pcmetal_delete_buffer(handle);
            }
        }

        public void SetBufferData(BufferHandle buffer, int offset, ReadOnlySpan<byte> data)
        {
            ulong handle = HandleOf(buffer);
            IntPtr contents = pcmetal_buffer_contents(handle);
            nuint length = pcmetal_buffer_length(handle);

            if (contents == IntPtr.Zero || (nuint)offset + (nuint)data.Length > length)
            {
                throw new ArgumentOutOfRangeException(nameof(offset), "Metal: buffer write is out of range.");
            }

            unsafe
            {
                data.CopyTo(new Span<byte>((void*)(contents + offset), data.Length));
            }
        }

        public unsafe PinnedSpan<byte> GetBufferData(BufferHandle buffer, int offset, int size)
        {
            ulong handle = HandleOf(buffer);
            IntPtr contents = pcmetal_buffer_contents(handle);
            return new PinnedSpan<byte>((void*)(contents + offset), size);
        }

        // ----------------------------------------------------------------- textures

        public ulong CreateTexture(TextureCreateInfo info, out MetalPixelFormat format)
        {
            format = MetalFormats.ToMetal(info.Format);

            if (format == MetalPixelFormat.Unknown)
            {
                throw new NotSupportedException($"Metal: the texture format {info.Format} is not mapped.");
            }

            int type = info.Target switch
            {
                Target.Texture1D => 0,
                Target.Texture2D => 1,
                Target.Texture3D => 2,
                Target.Cubemap => 3,
                Target.Texture2DArray => 4,
                Target.Texture2DMultisample => 1,
                _ => 1,
            };

            ulong handle = pcmetal_create_texture(
                (int)format,
                type,
                info.Width,
                info.Height,
                info.Depth,
                info.Levels,
                info.GetLayers(),
                usage: 3,
                shared: 0);

            if (handle == 0)
            {
                throw new InvalidOperationException("Metal: could not create a texture.");
            }

            _textures.Add(handle);
            return handle;
        }

        public unsafe void UploadTexture(ulong texture, int level, int layer, ReadOnlySpan<byte> data, int width, int height)
        {
            fixed (byte* pointer = data)
            {
                int status = pcmetal_upload_texture(
                    texture,
                    level,
                    layer,
                    (IntPtr)pointer,
                    (nuint)data.Length,
                    0,
                    0,
                    width,
                    height);

                if (status != 0)
                {
                    Logger.Warning?.PrintMsg(LogClass.Gpu, "Metal: a texture upload failed");
                }
            }
        }

        public void DeleteTexture(ulong texture)
        {
            if (_textures.Remove(texture))
            {
                pcmetal_delete_texture(texture);
            }
        }

        // ----------------------------------------------------------------- samplers

        public ulong CreateSampler(SamplerCreateInfo info)
        {
            ulong handle = pcmetal_create_sampler(
                (int)info.MinFilter,
                (int)info.MagFilter,
                (int)info.MipFilter,
                (int)info.AddressU,
                (int)info.AddressV,
                (int)info.AddressW,
                info.LodBias,
                0f,
                1000f,
                (int)info.CompareOp,
                (int)info.MaxAnisotropy,
                0);

            _samplers.Add(handle);
            return handle;
        }

        public void DeleteSampler(ulong sampler)
        {
            if (_samplers.Remove(sampler))
            {
                pcmetal_delete_sampler(sampler);
            }
        }

        // ----------------------------------------------------------------- icons

        /// <summary>
        /// Names the shader pair the draw uses.
        ///
        /// The keys are the same ones the warm-up used, so the libraries are
        /// already built: a program creation during play costs two hashes and a
        /// dictionary lookup, not a translation and not a Metal compile.
        /// </summary>
        public MetalProgram CreateProgram(ShaderSource[] shaders, ShaderInfo info)
        {
            _ = info;

            string vertexKey = string.Empty;
            string fragmentKey = string.Empty;
            string computeKey = string.Empty;

            foreach (ShaderSource shader in shaders)
            {
                switch (shader.Stage)
                {
                    case ShaderStage.Vertex:
                        vertexKey = ShaderKey.FromShader(shader.Binary);
                        break;
                    case ShaderStage.Fragment:
                        fragmentKey = ShaderKey.FromShader(shader.Binary);
                        break;
                    case ShaderStage.Compute:
                        computeKey = ShaderKey.FromShader(shader.Binary);
                        break;
                }
            }

            if (computeKey.Length > 0)
            {
                return new MetalProgram(computeKey);
            }

            if (vertexKey.Length == 0 || fragmentKey.Length == 0)
            {
                throw new NotSupportedException("Metal: a program needs a vertex and a fragment shader.");
            }

            return new MetalProgram(vertexKey, fragmentKey);
        }

        // ------------------------------------------------------------------- info

        public HardwareInfo HardwareInfo() => new("Apple", "Apple GPU", "Metal");

        public void Dispose()
        {
            foreach (ulong handle in _buffers.Values)
            {
                pcmetal_delete_buffer(handle);
            }

            foreach (ulong handle in _textures)
            {
                pcmetal_delete_texture(handle);
            }

            foreach (ulong handle in _samplers)
            {
                pcmetal_delete_sampler(handle);
            }

            _buffers.Clear();
            _textures.Clear();
            _samplers.Clear();
        }
    }
}

#endif
