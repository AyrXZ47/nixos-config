{ pkgs }:
# DuckDuckGo MCP: paquete Python real (0.1.2) en vez de `uvx` contra PyPI.
# Compartido por los hosts de escritorio (nixpkgs unstable: mcp_1) y el
# celular nix-on-droid (nixpkgs 25.11: mcp 1.15). Dependencias en nixpkgs:
# beautifulsoup4, httpx y mcp[cli].
pkgs.python3Packages.buildPythonApplication rec {
  pname = "duckduckgo-mcp-server";
  version = "0.1.2";
  pyproject = true;

  src = pkgs.fetchurl {
    # PyPI sirve el sdist con guion bajo; `fetchPypi` arma guiones y da 404.
    url = "https://files.pythonhosted.org/packages/cf/23/d176f8910d55d270c1ceb9035e2c63e06df99237376e46444819acf78ae0/duckduckgo_mcp_server-0.1.2.tar.gz";
    hash = "sha256-mq8YiIii2M8utJAgXR7CFZUkKHeq0HDxrddQeVv+3S4=";
  };

  build-system = [ pkgs.python3Packages.hatchling ];
  dependencies = with pkgs.python3Packages; [
    beautifulsoup4
    httpx
    # 0.1.2 importa `mcp.server.fastmcp` (API v1); `mcp` 2.x lo renombró.
    # En unstable el paquete v1 se llama mcp_1; en 25.11 el `mcp` es el v1.
    (if pkgs.python3Packages ? mcp_1 then pkgs.python3Packages.mcp_1 else pkgs.python3Packages.mcp)
    typer
    rich
    click
    python-dotenv
  ];

  doCheck = false;
  meta.mainProgram = "duckduckgo-mcp-server";
}
