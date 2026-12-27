"""Fixes the vendor's audio_drv.ko, which has no source. Four faults of its own:
- driver_putjob() takes the job queue's mutex, but gs.ko calls it from a
  tasklet. When the worker holds it the tasklet sleeps in atomic context and
  the kernel panics. The queue is now guarded by BH-off, which is enough on
  one core; the grab buffer's mutex stays, it is never taken there.
- process_driver_stop() builds both directions' stop job in one global, so
  microphone and speaker stopping together corrupt the workqueue. It goes
  through audio_drv_stop.c, one at a time.
- audio_out_handler() gives a speaker that takes nothing 3 times the audio's
  length, counted in msleep(1). At this kernel's HZ=100 each is 20 ms, not 1,
  so a 40 ms frame waited 4.8 s, and gs.ko panics, video and all, once a
  buffer has waited 5 s. The factor goes from 3000 to 500: 0.8 s.
- having given up, it leaves the port as it was, so a stuck speaker stays
  stuck for as long as audio keeps coming. playback_timed_out() resets it.
Relocations and that one constant change, none of the vendor's code. The
package's build runs this; the .mk has the commands."""
import os,struct,subprocess,sys
src,dst,pre=sys.argv[1:4]
subprocess.check_call([pre+'ld','-r','-u','local_bh_disable','-u','local_bh_enable','-u','_local_bh_enable','-o',dst+'.tmp',src]+sys.argv[4:])
b=bytearray(open(dst+'.tmp','rb').read()); os.unlink(dst+'.tmp'); shoff,=struct.unpack_from('<I',b,32); n,sx=struct.unpack_from('<HH',b,48)
S=[struct.unpack_from('<10I',b,shoff+40*i) for i in range(n)]
st=lambda s,o: b[S[s][4]+o:b.index(0,S[s][4]+o)].decode()
sym=next(s for s in S if s[1]==2); syms=[struct.unpack_from('<IIIBBH',b,sym[4]+16*i) for i in range(sym[5]//16)]
nm=[st(sym[6],s[0]) for s in syms]; idx={x:i for i,x in enumerate(nm)}
text=next(i for i,s in enumerate(S) if st(sx,s[0])=='.text')
fn=sorted((s[1],s[2],nm[i]) for i,s in enumerate(syms) if s[3]&15==2 and s[5]==text)
own=lambda o: next((f for a,z,f in fn if a<=o<a+z),None)
M={'driver_putjob':'_local_bh_enable','audio_job_check':'local_bh_enable','process_driver_stop':'local_bh_enable','vg_dbg_read':'local_bh_enable'}
for r in S:
    if r[1]==9 and r[7]==text:
        for o in range(r[4],r[4]+r[5],8):
            a,i=struct.unpack_from('<II',b,o); s=nm[i>>8]; f=own(a)
            if s in('mutex_lock','mutex_unlock'):
                t=(M.get(f) and ('local_bh_disable' if s=='mutex_lock' else M[f])) or s
                print('%6x %-20s %s -> %s'%(a,f,s,t)); struct.pack_into('<I',b,o+4,idx[t]<<8|i&255)
if sys.argv[4:]:
    for r in S:
        if r[1]==9:
            for o in range(r[4],r[4]+r[5],8):
                a,i=struct.unpack_from('<II',b,o)
                if nm[i>>8]=='process_driver_stop' and i&255==2:
                    struct.pack_into('<I',b,o+4,idx['process_driver_stop_one']<<8|2); print('stop pointer at %x -> one at a time'%a)
a=next(a for a,z,f in fn if f=='audio_out_handler'); z=min(x for x,_,_ in fn if x>a) # its constants lie past its size
w=[o for r in S if r[1]==9 and r[7]==text for o in range(r[4],r[4]+r[5],8) if a<=struct.unpack_from('<I',b,o)[0]<z and nm[struct.unpack_from('<I',b,o+4)[0]>>8]=='___ratelimit']; assert len(w)==1,w
struct.pack_into('<I',b,w[0]+4,idx['playback_timed_out']<<8|b[w[0]+4]); print('%6x timeout -> reset the port'%struct.unpack_from('<I',b,w[0]))
a+=S[text][4]; z+=S[text][4]
w=[o for o in range(a,z,4) if struct.unpack_from('<I',b,o)[0]==3000]; assert len(w)==1,w
struct.pack_into('<I',b,w[0],500); print('%6x wait 3000 -> 500'%(w[0]-S[text][4]))
# the 3.3 kernel links only these; a position-independent stop.o brings others
bad={struct.unpack_from('<II',b,o)[1]&255 for r in S if r[1]==9 and S[r[7]][2]&2 for o in range(r[4],r[4]+r[5],8)}-{0,1,2,28,29,40,42,43,44}
assert not bad,'relocation types %s: build stop.o with -fno-pic'%bad
open(dst,'wb').write(b)
