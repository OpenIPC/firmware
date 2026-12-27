/* One stop at a time: process_driver_stop() builds the job of either
 * direction in the same global and zeroes it first. Process context only. */
extern int process_driver_stop(int);
extern void msleep(unsigned int);
static volatile unsigned long busy;
int process_driver_stop_one(int fd)
{
    unsigned long old; int r;
    for (;;) {
        __asm__ __volatile__("swp %0, %1, [%2]" : "=&r"(old) : "r"(1UL), "r"(&busy) : "memory");
        if (!old) break;
        msleep(1);
    }
    r = process_driver_stop(fd);
    busy = 0;
    return r;
}

/* Called where audio_out_handler() gives up on a write and asks ___ratelimit()
 * whether to say so; r6 is the interface there. The vendor's code leaves the
 * port as it was, and only a stop job resets it, which never comes while audio
 * keeps arriving. Reset it here: the next write starts it again. A stop job
 * runs on this same workqueue. First say, a few times, what the port was
 * doing: why it stops on some cameras is not known. */
extern int audio_drv_stop(int dir, int ssp);
extern int printk(const char *, ...);
extern volatile unsigned int *__arm_ioremap(unsigned long, unsigned long, unsigned int);
extern void __iounmap(volatile void *);
static void playback_state(int ssp)
{
    volatile unsigned int *port = __arm_ioremap(0x91300000 + ssp * 0x100000, 0x20, 0);
    volatile unsigned int *dma = __arm_ioremap(0x92600000, 0x200, 0);
    volatile unsigned int *codec = __arm_ioremap(0x90B00000, 0x20, 0);
    if (port && dma && codec) {
        volatile unsigned int *ch = dma + 0x140 / 4; /* playback's channel */
        unsigned int src = ch[2], stat = port[3];
        msleep(1);
        printk("audio_drv: port %x %x %x stat %x %x, codec %x %x, dma %x csr %x src %x %x left %x\n",
               port[0], port[2], port[4], stat, port[3], codec[0], codec[4],
               dma[7], ch[0], src, ch[2], ch[5]);
    }
    if (port) __iounmap(port);
    if (dma) __iounmap(dma);
    if (codec) __iounmap(codec);
}
static void __attribute__((used)) playback_reset(int ssp)
{
    static int said;
    if (said < 8) {
        said++;
        playback_state(ssp);
    }
    audio_drv_stop(1, ssp);
}
void __attribute__((naked)) playback_timed_out(void)
{
    __asm__("push {r0, r1, r4, lr}\n\t"
            "mov r0, r6\n\t"
            "bl playback_reset\n\t"
            "pop {r0, r1, r4, lr}\n\t"
            "b ___ratelimit");
}
