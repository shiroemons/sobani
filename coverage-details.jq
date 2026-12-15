# 関数の先頭と未通過のソース行は一致しないため、レポートとアーカイブをパスで照合する。
. as $archive
| [$report[0].targets[] | select(.name == "Sobani.app")]
| if length == 1 then .[0] else error("Sobani.app ターゲットが1件必要です") end
| del(.buildProductPath)
| .files |= map(
    .uncoveredLines = [
      $archive[.path][]?
      | select(.isExecutable and .executionCount == 0)
      | .line
    ]
    | .path |= sub("^.*/Sobani/"; "Sobani/")
    | if .path | startswith("/") then error("リポジトリ相対パスに変換できません") else . end
  )
