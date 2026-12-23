/* Reads iNaturalist's observations.csv on stdin and writes one uint32 pair per verifiable
   observation of a catalog species: species index, cell (row * 1440 + column of 0.25 degrees).
   Compiled and run by local_counts.py:  observation_cells <taxon map> <output> */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TAXA 8000000

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    int *species = malloc(TAXA * sizeof(int)), taxon, index;
    memset(species, -1, TAXA * sizeof(int));
    FILE *map = fopen(argv[1], "r"), *out = fopen(argv[2], "wb");
    if (!map || !out) return 1;
    while (fscanf(map, "%d %d", &taxon, &index) == 2) if (taxon < TAXA) species[taxon] = index;
    char *line = NULL;
    size_t size = 0;
    long rows = 0, kept = 0;
    getline(&line, &size, stdin); /* header */
    while (getline(&line, &size, stdin) > 0) {
        /* observation_uuid, observer_id, latitude, longitude, positional_accuracy, taxon_id, quality_grade, ... */
        char *field[8] = {line};
        int n = 0;
        rows++;
        for (char *c = line; *c && n < 7; c++) if (*c == '\t') { *c = 0; field[++n] = c + 1; }
        if (n < 7 || !*field[2] || !*field[3] || !strcmp(field[6], "casual")) continue;
        taxon = atoi(field[5]);
        if (taxon <= 0 || taxon >= TAXA || species[taxon] < 0) continue;
        int row = (atof(field[2]) + 90) * 4, column = (atof(field[3]) + 180) * 4;
        row = row < 0 ? 0 : row > 719 ? 719 : row;
        column = column < 0 ? 0 : column > 1439 ? 1439 : column;
        uint32_t pair[2] = {species[taxon], row * 1440 + column};
        fwrite(pair, sizeof pair, 1, out);
        kept++;
    }
    fprintf(stderr, "%ld observations, %ld of catalog species\n", rows, kept);
    return fclose(out) || rows == 0;
}
