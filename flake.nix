{
  description = "Standalone llama.cpp build with OpenVINO support (b8733)";

  inputs = {
    # メイン環境のキャッシュを引き継ぐ
    nixpkgs.url = "github:nixos/nixpkgs/nixos-25.11";
    # 正常動作が確認できているリビジョン(b8733)
    nixpkgs-master.url = "github:nixos/nixpkgs/0c9c74006a8a9198d5f9e98b5ffb284471cd4f4a";
  };

  outputs = { self, nixpkgs, nixpkgs-master }: let
    system = "x86_64-linux";
    pkgs = import nixpkgs-master { inherit system; };
    lib = pkgs.lib;

# 1. 浄化済みOpenVINO
    patched-openvino = pkgs.openvino.overrideAttrs (old: {
      postInstall = ''
        mkdir -p $python
        mv $out/python/* $python/
        rmdir $out/python

        # 独自階層のライブラリ(.so)を標準FHS階層(lib/)に引きずり出し、
        # autoPatchelfHook 等が正常に機能するようにする
        mkdir -p $out/lib
        if [ -d "$out/runtime/lib/intel64" ]; then
          mv $out/runtime/lib/intel64/* $out/lib/
          
          # === 追加・修正箇所 ===
          # CMakeが元のパスを探しに行っても実体(lib/)に辿り着けるように、
          # 元のディレクトリの場所にシンボリックリンクを張って騙す
          rm -rf $out/runtime/lib/intel64
          ln -s $out/lib $out/runtime/lib/intel64
          # ====================
        fi

        # CMakeのハードコードされたTBBパスを絶対パスへ置換（依存解決の爆弾解除）
        find $out -name "*.cmake" -type f -exec sed -i "s|\\''${CMAKE_CURRENT_LIST_DIR}/../3rdparty/tbb/lib/cmake/TBB|${lib.getDev pkgs.onetbb}/lib/cmake/TBB|g" {} +

        # llama.cpp が期待する相対パスに TBB の CMake ファイルを配置
        mkdir -p $out/runtime/3rdparty/tbb/lib/cmake
        ln -s ${lib.getDev pkgs.onetbb}/lib/cmake/TBB $out/runtime/3rdparty/tbb/lib/cmake/TBB
      '';
    });

  in {
    packages.${system}.default = (pkgs.llama-cpp.override {
      cudaSupport = false; 
    }).overrideAttrs (old: {
      pname = "llama-cpp-openvino";
      
      buildInputs = (old.buildInputs or []) ++ [ 
        patched-openvino
        pkgs.opencl-headers
        pkgs.ocl-icd
        pkgs.opencl-clhpp
        pkgs.onetbb 
      ];

      nativeBuildInputs = (old.nativeBuildInputs or []) ++ [ 
        pkgs.autoPatchelfHook 
      ];

      cmakeFlags = (old.cmakeFlags or []) ++ [
        "-DGGML_OPENVINO=ON"
        # CMakeにOpenVINOの設定ファイルが存在する独自階層を直接教える
        "-DOpenVINO_DIR=${patched-openvino}/runtime/cmake"
      ];

      # bash-completion生成コマンドがコケないよう、一時的にライブラリパスを通す
      postInstall = ''
        export LD_LIBRARY_PATH="${patched-openvino}/lib:${pkgs.onetbb}/lib:${pkgs.ocl-icd}/lib:$LD_LIBRARY_PATH"
      '' + old.postInstall;
    });
  };
}
