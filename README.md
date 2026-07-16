# nvortexChapel
Direct n-body solvers in Chapel, written for performance

## Install Chapel
Major Linux distros will have this package. On Fedora, you can run

	sudo dnf install chapel

Note that the rpm install here is for a single-locale (process) and no gpu. You'd need to build Chapel yourself if you want those features. The codes here should support multi-locale, but as yet do not have GPU kernels.

## Build and run the codes
This section is rough, but generally proceeds to increasing levels of performance.

	chpl --fast nbody01.chpl -o nbody01.bin
	./nbody01.bin --N=1000000 -nl 16

"locales" are multi-process (distributed) executions, multithreading is assumed inside each locale, control the number of threads with

	CHPL_RT_NUM_THREADS_PER_LOCALE=1 ./nbody02.bin --N=30000
	CHPL_RT_NUM_THREADS_PER_LOCALE=12 ./nbody02.bin --N=100000

This reaches 103-108 GF/s on a 12-core Ryzen 9900X. My own Vc version of this code reaches 1340 GF/s.

to run multiprocess on one machine, you need to compile chapel yourself:

	export CHPL_COMM=gasnet
	export CHPL_COMM_SUBSTRATE=udp
	make
	CHPL_RT_OVERSUBSCRIBED=yes ./nbody02.bin --N=100000 -nl 12

to run on an nvidia GPU, instead set these and compile from source:

	export CHPL_LOCALE_MODEL=gpu
	export CHPL_GPU=nvidia
	export CHPL_CUDA_PATH=/usr/local/cuda
	export CHPL_CUDA_PATH=/opt/cuda/11.2
	make

and your code must use here.gpus[0] to target the GPUs

The chapel compilation equivalent of `--fast-math` is `--no-ieee-float`
And its `-march=native` is `--specialize`

	chpl --fast --no-ieee-float --specialize nbody02.chpl -o nbody02.bin

that got it up to 17 and 193 GF/s on the 9900X

changing the inner loop's for to a foreach

	chpl --fast --no-ieee-float --specialize nbody03.chpl -o nbody03.bin
	CHPL_RT_NUM_THREADS_PER_LOCALE=12 ./nbody03.bin --N=100000

still 17 and 193 GF/s on the 9900X

AH! That was all double-precision, this new one is single:

	chpl --fast --no-ieee-float --specialize nbody04.chpl -o nbody04.bin
	CHPL_RT_NUM_THREADS_PER_LOCALE=12 ./nbody04.bin --N=100000

now we're at 43 and 498 GF/s - yay!

And if you have chapel 2.7 or better, use a vectorized math library:

	chpl --fast --no-ieee-float --specialize --vector-library LIBMVEC-X86 nbody04.chpl -o nbody04.bin


