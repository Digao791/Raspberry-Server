import sys, re, zipfile, shutil
src=sys.argv[1]; tmp=src+'.tmp'
order=['top','left','bottom','right','between','bar']
def fix(m):
    parts=re.findall(r'<w:(\w+) [^>]*/>', m.group(1)); els=re.findall(r'<w:\w+ [^>]*/>', m.group(1))
    els=sorted(els,key=lambda e: order.index(re.match(r'<w:(\w+)',e).group(1)))
    return '<w:pBdr>'+''.join(els)+'</w:pBdr>'
zin=zipfile.ZipFile(src); zout=zipfile.ZipFile(tmp,'w',zipfile.ZIP_DEFLATED)
for it in zin.infolist():
    data=zin.read(it.filename)
    if it.filename in ('word/document.xml','word/styles.xml'):
        data=re.sub(r'<w:pBdr>((?:<w:\w+ [^>]*/>)+)</w:pBdr>',fix,data.decode()).encode()
    zout.writestr(it,data)
zout.close(); shutil.move(tmp,src)
