#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#define n 64 //dimension of square matrices.
#ifndef T
#define T 16 //tile size
#endif

void printMat(int matA[n][n]);
void multMat(int matA[n][n], int matB[n][n]);

int main()
{
    time_t t;
    srand((unsigned) time(&t));
    int mat1[n][n];
    int mat2[n][n];

    for (int i = 0; i < n; i++){
            for (int j = 0; j < n; j++){
                    mat1[i][j] = rand() % 30;
            }
    }

    for (int i = 0; i < n; i++){
            for (int j = 0; j < n; j++){
                    mat2[i][j] = rand() % 30;
            }
    }

    struct timespec start, end;
    double time_spent;

    //matrix multiplication
    clock_gettime(CLOCK_REALTIME, &start);
    multMat(mat1, mat2);
    clock_gettime(CLOCK_REALTIME, &end);
    time_spent = (end.tv_sec - start.tv_sec) + (end.tv_nsec - start.tv_nsec) / 1000000000.0;
    printf("Elapsed time in seconds: %f \n", time_spent);

    return 0;
}

void multMat(int matA[n][n], int matB[n][n]){
        int result[n][n];

        for (int i = 0; i < n; i++)
                for (int j = 0; j < n; j++)
                        result[i][j] = 0;

        // Tiled multiply: same i-j-k order as the original, one T x T tile at a time
        for (int ii = 0; ii < n; ii += T)
          for (int jj = 0; jj < n; jj += T)
            for (int kk = 0; kk < n; kk += T)
              for (int i = ii; i < ii + T; i++)
                for (int j = jj; j < jj + T; j++)
                  for (int k = kk; k < kk + T; k++)
                    result[i][j] += matA[i][k] * matB[k][j];

#ifdef CHECK
        int ok = 1;
        for (int i = 0; i < n; i++)
          for (int j = 0; j < n; j++) {
            int ref = 0;
            for (int k = 0; k < n; k++)
              ref += matA[i][k] * matB[k][j];
            if (ref != result[i][j]) ok = 0;
          }
        printf("CHECK: %s\n", ok ? "tiled result matches" : "MISMATCH");
#endif
}

void printMat(int matA[n][n]){
        for (int i = 0; i < 4; i++){
                for (int j = 0; j < 4; j++){
                    printf("%d\t", matA[i][j]);
            }
        printf("\n");
    }
        printf("\n");
}
