"""Test helper: copy install.sh so that, just before the final restore, it
changes all three startup settings (as Helium's own starts would) and then
fails. A correct run must put all three back."""
import sys
s = open(sys.argv[1]).read()
a = '  json set-name "$UD/Local State" "$DIR" "$NAME" >/dev/null\n  restore_startup ||'
assert s.count(a) == 1, "anchor not found"
b = ('  json set-name "$UD/Local State" "$DIR" "$NAME" >/dev/null\n'
     '  json set-startup "$UD/Local State" "$DIR" "[\\"$DIR\\"]" false >/dev/null\n'
     '  die "INJECTED" "INJECTED"\n  restore_startup ||')
open(sys.argv[2], "w").write(s.replace(a, b))
