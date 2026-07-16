/*
  3D Gravitational N-Body Solver in Chapel
  Optimized for large-scale multi-node and multi-core execution.
*/

use BlockDist;  // Standard module for Block-distributed memory
use Time;       // For performance timing
use Math;       // For sqrt, sin, floor
use IO;         // For formatted output

// Command-line parameters
config const N: int = 100000;          // Number of particles (e.g., 100k to 1M)
config const G: real = 6.6743e-11;     // Gravitational constant
config const eps: real = 1e-9;         // Softening factor to prevent division-by-zero
config const printSample: bool = true; // Flag to print verification sample

// Particle representation
record Particle {
  var x, y, z: real;
  var radius: real;
  var mass: real;
}

proc main() {
  writeln("Initializing N-Body solver with N = ", N, " on ", numLocales, " locale(s)...");

  // 1. Define global 1D index space and its distributed Block mapping
  const Space = {0..N-1};
  const DistSpace = Space dmapped Block(boundingBox=Space);

  // 2. Allocate distributed arrays across the cluster
  var particles: [DistSpace] Particle;
  var accelerations: [DistSpace] (real, real, real);

  // Initialize particles in parallel
  // To avoid remote writes during generation, each node initializes its own chunk
  forall i in DistSpace {
    const seed = i : real;
    const rx = sin(seed * 12.9898) * 43758.5453;
    const ry = sin(seed * 78.233) * 43758.5453;
    const rz = sin(seed * 45.164) * 43758.5453;
    const rm = sin(seed * 93.412) * 43758.5453;

    particles[i] = new Particle(
      x = (rx - floor(rx)) * 1000.0,
      y = (ry - floor(ry)) * 1000.0,
      z = (rz - floor(rz)) * 1000.0,
      radius = 1.0,
      mass = (rm - floor(rm)) * 1.0e11 + 1.0e9
    );
  }

  writeln("Data initialization complete. Starting computation...");

  // Instantiate and start stopwatch
  var t: stopwatch;
  t.start();

  // Execute the pairwise O(N^2) gravity calculation.
  // 'coforall' spawns one task per locale (process) in parallel.
  coforall loc in Locales do on loc {
    
    // Step A: Bulk copy the complete particles array to this locale's local RAM.
    // This reduces network communications down to a single bulk transfer.
    var locParticles: [Space] Particle = particles;

    // Step B: Transpose from AoS to local SoA for contiguous cache alignment.
    var locX: [Space] real;
    var locY: [Space] real;
    var locZ: [Space] real;
    var locM: [Space] real;

    forall i in Space {
      const p = locParticles[i];
      locX[i] = p.x;
      locY[i] = p.y;
      locZ[i] = p.z;
      locM[i] = p.mass;
    }

    // Step C: Determine which indices this particular locale is responsible for.
    const localSubdomain = DistSpace.localSubdomain();

    // Step D: Calculate accelerations in parallel on the locale's cores.
    forall i in localSubdomain {
      var acc_x = 0.0;
      var acc_y = 0.0;
      var acc_z = 0.0;

      const px = locX[i];
      const py = locY[i];
      const pz = locZ[i];

      // Inner loop evaluates all interactions.
      // Branchless execution (allowing i == j) allows back-end compiler auto-vectorization.
      for j in Space {
        const dx = locX[j] - px;
        const dy = locY[j] - py;
        const dz = locZ[j] - pz;
        
        const distSqr = dx*dx + dy*dy + dz*dz + eps;
        const invDist = 1.0 / sqrt(distSqr);
        const invDist3 = invDist * invDist * invDist;
        
        const f = G * locM[j] * invDist3;
        
        acc_x += dx * f;
        acc_y += dy * f;
        acc_z += dz * f;
      }

      // Write results directly to the local segment of the distributed array.
      accelerations[i] = (acc_x, acc_y, acc_z);
    }
  }

  t.stop();
  const elapsed = t.elapsed();

  // FLOPS Accounting:
  // - 3 subtractions (dx, dy, dz)
  // - 3 multiplications & 3 additions (distSqr calculation + eps)
  // - 1 square root & 1 division (invDist)
  // - 2 multiplications (invDist3)
  // - 2 multiplications (f)
  // - 3 multiplications & 3 additions (acc_x, acc_y, acc_z accumulation)
  // Total operations per pairwise interaction: exactly 21 FLOPs.
  const flopsPerInteraction = 21;
  const totalInteractions = (N : real) * (N : real);
  const totalFlops = totalInteractions * flopsPerInteraction;
  const gflops = (totalFlops / 1.0e9) / elapsed;

  writeln("=============================================");
  writef("Elapsed Time       : %.6f seconds\n", elapsed);
  writef("Total Operations   : %.3e FLOPs\n", totalFlops);
  writef("Performance Rate   : %.3f GFlop/s\n", gflops);
  writeln("=============================================");

  // Print a small slice of results for correctness verification
  if printSample && N >= 5 {
    writeln("Sample Accelerations (first 5 particles):");
    for i in 0..4 {
      const (ax, ay, az) = accelerations[i];
      writef("Particle [%d]: acc = (%.6e, %.6e, %.6e)\n", i, ax, ay, az);
    }
  }
}
