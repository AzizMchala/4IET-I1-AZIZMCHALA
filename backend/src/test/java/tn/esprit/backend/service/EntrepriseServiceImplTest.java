package tn.esprit.backend.service;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import tn.esprit.backend.entity.Entreprise;
import tn.esprit.backend.repository.EntrepriseRepository;
import tn.esprit.backend.service.impl.EntrepriseServiceImpl;

import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class EntrepriseServiceImplTest {

    @Mock
    EntrepriseRepository entrepriseRepository;

    @InjectMocks
    EntrepriseServiceImpl entrepriseService;

    private Entreprise sample() {
        return Entreprise.builder().id(1L).nom("Esprit").adresse("Tunis").build();
    }

    @Test
    void addEntreprise_savesAndReturns() {
        Entreprise e = sample();
        when(entrepriseRepository.save(e)).thenReturn(e);
        assertEquals("Esprit", entrepriseService.addEntreprise(e).getNom());
        verify(entrepriseRepository).save(e);
    }

    @Test
    void updateEntreprise_saves() {
        Entreprise e = sample();
        when(entrepriseRepository.save(e)).thenReturn(e);
        assertSame(e, entrepriseService.updateEntreprise(e));
    }

    @Test
    void getEntrepriseById_found() {
        when(entrepriseRepository.findById(1L)).thenReturn(Optional.of(sample()));
        assertNotNull(entrepriseService.getEntrepriseById(1L));
    }

    @Test
    void getEntrepriseById_notFound_returnsNull() {
        when(entrepriseRepository.findById(99L)).thenReturn(Optional.empty());
        assertNull(entrepriseService.getEntrepriseById(99L));
    }

    @Test
    void getAllEntreprises_returnsList() {
        when(entrepriseRepository.findAll()).thenReturn(List.of(sample(), sample()));
        assertEquals(2, entrepriseService.getAllEntreprises().size());
    }

    @Test
    void deleteEntreprise_callsRepository() {
        entrepriseService.deleteEntreprise(1L);
        verify(entrepriseRepository).deleteById(1L);
    }
}
