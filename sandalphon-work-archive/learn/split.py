import sys
src,learn,tune=sys.argv[1:4]
L=open(learn,'w'); T=open(tune,'w')
for line in open(src):
    h=5381
    for b in line.split('\t')[0].lower().encode():
        h=((h*33)&0xFFFFFFFFFFFFFFFF)^b
    (L if (h%1000)%10<6 else T).write(line)
