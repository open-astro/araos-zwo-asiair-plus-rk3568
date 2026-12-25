"""Rebuild a Rockchip LDR loader with a new 471 payload and a matching RKNS (idb v2) header.
usage: mkloader471.py <in-loader> <471-payload|--same> <out-loader>
Layout learned from the stock rk356x loader: 471 = [UsbHead(RKNS hdr 2048 B), ddr], 472 = [usbplug].
RKNS image0 = 471 payload, image1 = usbplug; fields (offset_blk u16, size_blk u16, flag, counter, 8 rsvd, hash[64]) @120+88*i;
header hash = sha256(hdr[0:1536]) @1536."""
import sys,struct,hashlib
def _tbl():
    t=[]
    for i in range(256):
        c=i<<24
        for _ in range(8): c=((c<<1)^0x04C10DB7) if c&0x80000000 else c<<1
        t.append(c&0xffffffff)
    return t
_T=_tbl()
def crc(b):  # Rockchip CRC32, poly 0x04C10DB7 (same as rkloader_swap.py)
    a=0
    for x in b: a=((a<<8)^_T[(a>>24)^x])&0xffffffff
    return a
H='<IHII7sIBIBBIBBIBBB'; E='<BI40sIII'
src,payload,out=sys.argv[1:4]
L=open(src,'rb').read(); assert struct.unpack('<I',L[-4:])[0]==crc(L[:-4])
h=struct.unpack_from(H,L,0); hsize=h[1]; n471,o471,es=h[6],h[7],h[8]; n472,o472=h[9],h[10]; nld,old=h[12],h[13]
ents=[]
for n,o in [(n471,o471),(n472,o472),(nld,old)]:
    for i in range(n):
        sz,typ,nm,do,ds,dl=struct.unpack_from(E,L,o+i*es); ents.append([typ,nm,bytearray(L[do:do+ds]),dl])
assert [e[0] for e in ents[:3]]==[1,1,2] and bytes(ents[0][2][:4])==b'RKNS'
hdr,ddr,plug=ents[0][2],ents[1][2],ents[2][2]
new=bytearray(ddr) if payload=='--same' else bytearray(open(payload,'rb').read())
new+=b'\0'*((-len(new))%2048)
nh=bytearray(hdr)
def setimg(i,off,data):
    o=120+88*i; struct.pack_into('<HH',nh,o,off,len(data)//512); nh[o+24:o+88]=hashlib.sha256(data).digest().ljust(64,b'\0')
setimg(0,4,new); setimg(1,4+len(new)//512,plug)
nh[1536:1600]=hashlib.sha256(bytes(nh[:1536])).digest().ljust(64,b'\0')
if payload=='--same': assert nh==hdr, 'RKNS rebuild differs from original'
ents[0][2]=nh; ents[1][2]=new; ents[1][1]=('ums-bootmode' if payload!='--same' else ents[1][1].decode('utf-16le').rstrip('\0')).encode('utf-16le')[:40].ljust(40,b'\0')
tbl=hsize; data=tbl+len(ents)*57; table=b''; blob=b''
for typ,nm,d,dl in ents: table+=struct.pack(E,57,typ,nm,data+len(blob),len(d),dl); blob+=bytes(d)
o=bytes(L[:hsize])+table+blob; o+=struct.pack('<I',crc(o)); open(out,'wb').write(o); print('wrote',out,len(o))
