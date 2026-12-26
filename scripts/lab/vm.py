"""Disposable KVM guests with four TAPs each. No user networking or physical NICs."""
import fcntl
import hashlib
import os
import re
import socket
import struct
import subprocess
import sys
import time
import uuid
from pathlib import Path
from shlex import split


def attach(name, args):
    fds = []
    home = os.open('/proc/self/ns/net', os.O_RDONLY)
    for i in range(4):
        idx = i + 4 * (name == 'b')
        ns = {0: 'a', 4: 'spare', 6: 'b', 7: 'b'}.get(idx)
        if ns:
            os.setns(os.open('/run/netns/' + ns, os.O_RDONLY), os.CLONE_NEWNET)
        fd = os.open('/dev/net/tun', os.O_RDWR)
        # TUNSETIFF, IFF_TAP | IFF_NO_PI. Pass the open fd across namespaces.
        fcntl.ioctl(fd, 0x400454ca, struct.pack("16sH", f'eth{idx}'.encode(), 0x1002))
        os.setns(home, os.CLONE_NEWNET)
        fds.append(fd)
        mac = f"02:cc:5b:00:0{1 if name == 'a' else 2}:0{i}"
        args += ['-netdev', f'tap,id=n{i},fd={fd}', '-device',
                 f'virtio-net-pci,speed=1000,duplex=full,netdev=n{i},mac={mac}']
    return fds


def start(name, disk, update=None):
    assert name in ('a', 'b')
    args=split('qemu-system-x86_64 -nodefaults -display none -no-user-config -machine pc,accel=kvm -cpu host -smp 2')
    args+=['-name','lede-lab-'+name,'-smbios','type=1,product=IsolatedLab-'+name,
          '-m',str({'a':1024,'b':2048}[name]),
          '-chardev',f'socket,id=con,path={name}.sock,server=on,wait=off,logfile={name}.boot',
          '-serial','chardev:con','-monitor','unix:'+name+'.mon,server=on,wait=off']
    if name=='b':
        if not Path('vars.fd').exists(): subprocess.check_call(['cp','/usr/share/OVMF/OVMF_VARS_4M.fd','vars.fd'])
        args+=split('-drive if=pflash,unit=0,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,unit=1,format=raw,file=vars.fd -device virtio-scsi-pci,id=scsi')
    else:
        args+=split('-device ich9-ahci,id=ahci')
    args+=['-drive',f'file={disk},if=none,id=root,format=qcow2','-device', ('scsi-hd,bus=scsi.0' if name=='b' else 'ide-hd,bus=ahci.0')+',drive=root,bootindex=1']
    if update: args+=['-drive',f'file={update},format=raw,if=virtio,readonly=on']
    fds = attach(name, args)
    with open(name+'.err','wb') as f: p=subprocess.Popen(args,pass_fds=fds,stdout=f,stderr=f,stdin=subprocess.DEVNULL)
    Path(name+'.pid').write_text(str(p.pid))
    time.sleep(.8)
    if p.poll()!=None: raise RuntimeError(Path(name+'.err').read_text())
    print(name,p.pid)


def digest(path):
    with open(path, 'rb') as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def run(name, cmd, limit=30):
    assert name in ('a', 'b')
    if '__MIGRATE__' in cmd:
        migration = Path(__file__).resolve().parents[2] / 'vm/isolated/migrate.sh'
        cmd = cmd.replace('__MIGRATE__', migration.read_text())
    cmd = cmd.replace('__RUN__', Path(__file__).with_name('candidate').read_text().split()[0])
    src = Path(name + '.gz')
    if '__SHA__' in cmd:
        cmd = cmd.replace('__SHA__', digest(src)).replace('__SIZE__', str(src.stat().st_size))
    cmd = cmd.replace('__INDEX__', digest('packages/Packages'))
    cmd = cmd.replace('__KEYSHA__', digest('key-build.pub')).replace('\t', ' ')
    mark=uuid.uuid4().hex[:8]
    s=socket.socket(socket.AF_UNIX)
    s.connect(name+'.sock')
    s.settimeout(.1)
    s.sendall(b'\r')
    time.sleep(.1)
    try:
        while s.recv(65536): pass
    except TimeoutError: pass
    line=f"stty -echo; printf '\\n%s%s\\n' BEGIN {mark}; (\n{cmd}\n); printf '\\n%s%s:%d\\n' END {mark} $?\r"
    s.sendall(line.encode())
    raw=b''
    stop=time.monotonic()+limit
    while time.monotonic()<stop:
        try: data=s.recv(65536)
        except TimeoutError: continue
        if not data: break
        raw+=data
        m=re.search(rb'END'+mark.encode()+rb':([0-9]+)\r?\n',raw)
        if m:
            out=raw[:m.start()].split(b'BEGIN'+mark.encode())[-1].decode(errors='replace').strip()
            print(out)
            return int(m[1])
    print('serial timeout',name)
    return 124


if __name__=='__main__':
    assert socket.gethostname() == 'IsolatedLab-peer' and Path.cwd() == Path('/tmp/isolated')
    if sys.argv[1]=='start': start(*sys.argv[2:])
    else: sys.exit(run(sys.argv[1],sys.stdin.read(),int(sys.argv[2]) if len(sys.argv)>2 else 30))
