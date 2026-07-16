/*
  3D Gravitational N-Body Solver in Chapel
  Optimized for large-scale multi-node and multi-core execution.
*/

use BlockDist;  // Standard module for Block-distributed memory
use Time;       // For performance timing
use Math;       // For sqrt, sin, floor
use IO;         // For formatted output

// Command-line parameters - Modified to use real(32)
config const N: int = 100000;          
config const G: real(32) = 6.6743e-11: real(32);     
config const eps: real(32) = 1e-9: real(32);         
config const printSample: bool = true; 

// Particle representation updated to real(32)
record Particle {
  var x, y, z: real(32);
  var radius: real(32);
  var mass: real(32);
}

proc main() {
  writeln("Initializing N-Body solver with N = ", N, " on ", numLocales, " locale(s)...");

  const Space = {0..N-1};
  const DistSpace = Space dmapped new blockDist(boundingBox=Space);

  var particles: [DistSpace] Particle;
  var accelerations: [DistSpace] (real(32), real(32), real(32));

  // Initialize particles in parallel using single precision
  forall i in DistSpace {
    const seed = i : real(32);
    const rx = sin(seed * 12.9898: real(32)) * 43758.5453: real(32);
    const ry = sin(seed * 78.233: real(32)) * 43758.5453: real(32);
    const rz = sin(seed * 45.164: real(32)) * 43758.5453: real(32);
    const rm = sin(seed * 93.412: real(32)) * 43758.5453: real(32);

    particles[i] = new Particle(
      x = (rx - floor(rx)) * 1000.0: real(32),
      y = (ry - floor(ry)) * 1000.0: real(32),
      z = (rz - floor(rz)) * 1000.0: real(32),
      radius = 1.0: real(32),
      mass = (rm - floor(rm)) * 1.0e11: real(32) + 1.0e9: real(32)
    );
  }

  writeln("Data initialization complete. Starting computation...");

  var t: stopwatch;
  t.start();

  coforall loc in Locales do on loc {
    
    // Bulk copy
    var locParticles: [Space] Particle = particles;

    // Local SoA arrays in single-precision
    var locX: [Space] real(32);
    var locY: [Space] real(32);
    var locZ: [Space] real(32);
    var locM: [Space] real(32);

    forall i in Space {
      const p = locParticles[i];
      locX[i] = p.x;
      locY[i] = p.y;
      locZ[i] = p.z;
      locM[i] = p.mass;
    }

    const localSubdomain = DistSpace.localSubdomain();

    forall i in localSubdomain {
      var acc_x = 0.0: real(32);
      var acc_y = 0.0: real(32);
      var acc_z = 0.0: real(32);

      const px = locX[i];
      const py = locY[i];
      const pz = locZ[i];

      // Sequential/SIMD loop
      foreach j in Space with (ref acc_x, ref acc_y, ref acc_z) {
        const dx = locX[j] - px;
        const dy = locY[j] - py;
        const dz = locZ[j] - pz;
        
        const distSqr = dx*dx + dy*dy + dz*dz + eps;
        const invDist = 1.0: real(32) / sqrt(distSqr);
        const invDist3 = invDist * invDist * invDist;
        
        const f = G * locM[j] * invDist3;
        
        acc_x += dx * f;
        acc_y += dy * f;
        acc_z += dz * f;
      }

      accelerations[i] = (acc_x, acc_y, acc_z);
    }
  }

  t.stop();
  const elapsed = t.elapsed();

  const flopsPerInteraction = 21;
  const totalInteractions = (N : real) * (N : real);
  const totalFlops = totalInteractions * flopsPerInteraction;
  const gflops = (totalFlops / 1.0e9) / elapsed;

  writeln("=============================================");
  writef("Elapsed Time       : %.6dr seconds\n", elapsed);
  writef("Total Operations   : %.3er FLOPs\n", totalFlops);
  writef("Performance Rate   : %.3dr GFlop/s\n", gflops);
  writeln("=============================================");

  if printSample && N >= 5 {
    writeln("Sample Accelerations (first 5 particles):");
    for i in 0..4 {
      const (ax, ay, az) = accelerations[i];
      writef("Particle [%i]: acc = (%.6er, %.6er, %.6er)\n", i, ax, ay, az);
    }
  }
}
