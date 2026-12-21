import re,sys
for p in sys.argv[1:]:
    s=open(p).read()
    j="    }\n\n" if p.endswith("Tests.swift") else ""
    s=re.sub(r"<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n", lambda m: m.group(2)+j+m.group(1), s, flags=re.S)
    open(p,"w").write(s)
