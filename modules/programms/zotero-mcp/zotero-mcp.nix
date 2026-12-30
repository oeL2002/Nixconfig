{
  config,
  pkgs,
  ...
}: let
  package = import ./package.nix {inherit pkgs;};
in {
  # Claude, Codex, and Antigravity CLI receive this bundle through _module.args.
  # Keeping the package and wrapper here prevents their MCP definitions from
  # drifting.
  _module.args.zoteroMcp = {
    inherit package;

    # Codex prompts for every other Zotero tool, including tools added by a
    # future server release. These tools only read data or add new data.
    autoApproveTools = [
      "scite_check_retractions"
      "scite_enrich_item"
      "scite_enrich_search"
      "zotero_add_item"
      "zotero_add_item_relation"
      "zotero_advanced_search"
      "zotero_attach_file"
      "zotero_create_annotation"
      "zotero_create_collection"
      "zotero_export_bibliography"
      "zotero_find_duplicates"
      "zotero_find_related_papers"
      "zotero_get_annotations"
      "zotero_get_attachment_path"
      "zotero_get_collection_items"
      "zotero_get_collections"
      "zotero_get_item_children"
      "zotero_get_item_fulltext"
      "zotero_get_item_metadata"
      "zotero_get_item_related"
      "zotero_get_notes"
      "zotero_get_page_layout"
      "zotero_get_pdf_outline"
      "zotero_get_recent"
      "zotero_get_search_database_status"
      "zotero_get_tags"
      "zotero_library_coverage"
      "zotero_list_libraries"
      "zotero_read_pdf_pages"
      "zotero_search_by_citation_key"
      "zotero_search_by_tag"
      "zotero_search_collections"
      "zotero_search_items"
      "zotero_semantic_search"
      "zotero_switch_library"
      "zotero_synthesize_annotations"
    ];

    # These tools overwrite or remove existing data. Additive tools such as
    # zotero_add_item and zotero_attach_file remain automatically approved.
    riskyTools = [
      "zotero_batch_update"
      "zotero_delete_annotation"
      "zotero_delete_collection"
      "zotero_delete_item"
      "zotero_manage_note"
      "zotero_merge_duplicates"
      "zotero_remove_item_relation"
      "zotero_set_item_collections"
      "zotero_update_annotation"
      "zotero_update_item"
    ];

    command = "${pkgs.writeShellScript "zotero-mcp-wrapped" ''
      set -e
      : "''${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
      set -a
      . "${config.age.secrets."zotero-mcp.env".path}"
      set +a
      exec ${package}/bin/zotero-mcp serve "$@"
    ''}";
  };

  # Decrypted at runtime. The API key never enters the Nix store or Git.
  age.secrets."zotero-mcp.env".file = ../../../secrets/zotero-mcp.env.age;
}
