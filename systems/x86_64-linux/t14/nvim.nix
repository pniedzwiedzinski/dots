{ pkgs, ... }:
{
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    # No plugin here needs the Python or Ruby providers (new 26.05 default).
    withPython3 = false;
    withRuby = false;

    # The plugin set from voidrice's Plug list, installed by Nix instead of
    # vim-plug, plus conform.nvim for formatting.
    plugins = with pkgs.vimPlugins; [
      vim-surround
      nerdtree
      goyo-vim
      vimagit
      vimwiki
      vim-airline
      vim-commentary
      vim-css-color
      conform-nvim
    ];

    # Tools called from the config: formatters and voidrice's <leader>s.
    extraPackages = with pkgs; [
      nixfmt
      shellcheck
    ];

    extraConfig = builtins.readFile ./nvim/init.vim;

    # Format Nix files with nixfmt on save (same formatter as the CI check).
    # conform.nvim keeps the buffer unchanged if the formatter fails.
    initLua = ''
      require("conform").setup({
        formatters_by_ft = {
          nix = { "nixfmt" },
        },
        format_on_save = {
          timeout_ms = 2000,
          lsp_format = "never",
        },
      })
    '';
  };
}
