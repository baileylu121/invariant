/^Metadata/ {
  for (field = 1; field <= NF; field++) {
    if ($field ~ /^used=/)  used_bytes  += substr($field, 6)
    if ($field ~ /^total=/) total_bytes += substr($field, 7)
  }
}
END {
  if (total_bytes > 0) printf "%d\n", (used_bytes * 100) / total_bytes
}
