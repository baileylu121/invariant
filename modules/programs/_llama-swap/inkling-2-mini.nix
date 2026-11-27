{
  inputs,
  system,
  pkgs,
  llama-swap-lib,
  ...
}:
let
  inherit (pkgs) lib;
  hf = llama-swap-lib.fetchHuggingFace;
  repo = "https://huggingface.co/ji-farthing/Inkling-2-Mini-ik-llama-GGUF/resolve/39220dbe8d8fc306c411b025efedc61c2ea877f4";

  ik-llama-cpp = inputs.ik-llama-cpp.packages.${system}.cuda.overrideDerivation (oldAttrs: {
    cmakeFlags =
      builtins.filter (f: !(lib.hasPrefix "-DCMAKE_CUDA_ARCHITECTURES" f)) (oldAttrs.cmakeFlags or [ ])
      ++ [
        "-DCMAKE_CUDA_ARCHITECTURES=120"
        "-DCMAKE_C_FLAGS=-march=znver5"
        "-DCMAKE_CXX_FLAGS=-march=znver5"
      ];
  });

  inkling = hf {
    url = "${repo}/Inkling-2-Mini-ik_llama-IQ4_KS.gguf";
    name = "Inkling-2-Mini-ik_llama-IQ4_KS.gguf";
    hash = "sha256-CZhYpJFHreqUFBcJvD88GIKe59Oj8dBV8W0/6DVYah8=";
  };
in
{
  _class = "llama-swap";

  models."Inkling 2 Mini" = {
    cmd = llama-swap-lib.formatLlamaCmd {
      package = ik-llama-cpp;

      args = {
        # No DFlash2 draft: at temp 1.0 it gave code +12%, prose -15%, and needs a finite top-k.
        model = inkling;

        # q4_0 KV: KLD 0.0063 vs 0.0028 for q8_0, but twice the context; other types lose the fast decode kernel.
        ctx-size = 262144;
        swa-compress = true;
        cache-type-k = "q4_0";
        cache-type-v = "q4_0";
        k-cache-hadamard = true;
        v-cache-hadamard = true;
        flash-attn = "on";

        # Batched expert offload keeps a GPU copy of every looped CPU expert (6.5 GB), so keep it off.
        cuda-params = "offload-batch-size=1000000";
        # Looped core layers are read 3x per token, so they get the spare VRAM; --fit can't express this.
        gpu-layers = 99;
        override-tensor = [
          "'blk\\.(6|7|8)\\.ffn_.*_exps\\.=CUDA0'"
          "exps=CPU"
        ];
        batch-size = 4096;
        ubatch-size = 512;
        # SMT for decode halves TG; Zen5-only pinning loses ~18%.
        threads = 8;
        threads-batch = 16;
        parallel = 1;

        jinja = true;
        temp = 1.0;
        top-p = 1.0;
        min-p = 0.0;
        # top-k 0 still fully sorts the 200k vocab each token (21 vs 32 tok/s), so drop it from the chain.
        samplers = "'dry;tfs_z;typical_p;top_p;min_p;xtc;top_n_sigma;temperature;adaptive_p'";

        port = 16323;
      };

      env = {
        __NV_PRIME_RENDER_OFFLOAD = 1;
        __NV_PRIME_RENDER_OFFLOAD_PROVIDER = "NVIDIA-G0";
        __GLX_VENDOR_LIBRARY_NAME = "nvidia";
      };
    };

    proxy = "http://localhost:16323";
  };
}
